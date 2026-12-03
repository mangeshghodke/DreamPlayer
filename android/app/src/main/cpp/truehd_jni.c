/*
 * truehd_jni.c - FFmpeg AVCodecParser + TrueHD/MLP decoder JNI for Media3.
 *
 * Media3's MatroskaExtractor/Mp4Extractor uses TrueHdSampleRechunker, which
 * packs 10-16 TrueHD access units into a single DecoderInputBuffer. nextlib's
 * FfmpegAudioDecoder sends that chunk in one avcodec_send_packet() call without
 * av_parser_parse2() and also mis-handles TrueHD reset state, failing with
 * AVERROR_INVALIDDATA. Running FFmpeg's mlp_parser (av_parser_parse2) before
 * avcodec_send_packet() splits chunks cleanly into individual access units
 * and preserves full 16/24-bit PCM across 2/5.1/7.1 and 48/96/192 kHz.
 */
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <android/log.h>

#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
#include <libswresample/swresample.h>

#define TAG "truehd_jni"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

#define PCM_ENCODING_16BIT 2
#define PCM_ENCODING_32BIT 22

typedef struct {
    const AVCodec *codec;
    AVCodecContext *ctx;
    AVCodecParserContext *parser;
    AVPacket *pkt;
    AVFrame *frame;
    SwrContext *swr;
    enum AVSampleFormat outFmt;
    enum AVSampleFormat swrSrcFmt;
    AVChannelLayout swrSrcLayout;
    int swrSrcRate;
    int lastChannels;
    int lastSampleRate;
} TrueHdDec;

static int truehd_open_codec(TrueHdDec *d) {
    if (d->parser) {
        av_parser_close(d->parser);
        d->parser = NULL;
    }
    if (d->ctx) avcodec_free_context(&d->ctx);
    if (d->swr) swr_free(&d->swr);
    d->swrSrcFmt = AV_SAMPLE_FMT_NONE;
    d->swrSrcRate = 0;
    av_channel_layout_uninit(&d->swrSrcLayout);

    d->ctx = avcodec_alloc_context3(d->codec);
    if (!d->ctx) return -1;
    if (avcodec_open2(d->ctx, d->codec, NULL) < 0) {
        avcodec_free_context(&d->ctx);
        return -1;
    }
    d->parser = av_parser_init(AV_CODEC_ID_TRUEHD);
    if (!d->parser) {
        avcodec_free_context(&d->ctx);
        return -1;
    }
    return 0;
}

static void truehd_free(TrueHdDec *d) {
    if (!d) return;
    if (d->parser) av_parser_close(d->parser);
    if (d->swr) swr_free(&d->swr);
    if (d->frame) av_frame_free(&d->frame);
    if (d->pkt) av_packet_free(&d->pkt);
    if (d->ctx) avcodec_free_context(&d->ctx);
    av_channel_layout_uninit(&d->swrSrcLayout);
    free(d);
}

static int append_pcm(uint8_t **buf, size_t *len, size_t *cap, const uint8_t *src, size_t add) {
    if (*len + add > *cap) {
        size_t nc = *cap > 0 ? *cap : 32768;
        while (nc < *len + add) nc *= 2;
        uint8_t *nb = (uint8_t *)realloc(*buf, nc);
        if (!nb) return -1;
        *buf = nb;
        *cap = nc;
    }
    memcpy(*buf + *len, src, add);
    *len += add;
    return 0;
}

static int ensure_swr(TrueHdDec *d, AVFrame *f) {
    if (d->swr &&
        d->swrSrcFmt == (enum AVSampleFormat)f->format &&
        d->swrSrcRate == f->sample_rate &&
        av_channel_layout_compare(&d->swrSrcLayout, &f->ch_layout) == 0) {
        return 0;
    }
    if (d->swr) swr_free(&d->swr);
    av_channel_layout_uninit(&d->swrSrcLayout);
    av_channel_layout_copy(&d->swrSrcLayout, &f->ch_layout);
    d->swrSrcFmt = (enum AVSampleFormat)f->format;
    d->swrSrcRate = f->sample_rate;

    int ret = swr_alloc_set_opts2(
        &d->swr,
        &f->ch_layout, d->outFmt, f->sample_rate,
        &f->ch_layout, (enum AVSampleFormat)f->format, f->sample_rate,
        0, NULL);
    if (ret < 0 || !d->swr || swr_init(d->swr) < 0) {
        if (d->swr) swr_free(&d->swr);
        LOGE("truehd swr_init failed ret=%d fmt=%d rate=%d ch=%d",
             ret, f->format, f->sample_rate, f->ch_layout.nb_channels);
        return -1;
    }
    return 0;
}

static void decode_one_packet(TrueHdDec *d, const uint8_t *data, int size,
                              uint8_t **outBuf, size_t *outLen, size_t *outCap) {
    av_packet_unref(d->pkt);
    d->pkt->data = (uint8_t *)data;
    d->pkt->size = size;
    int sendRet = avcodec_send_packet(d->ctx, data ? d->pkt : NULL);
    if (sendRet < 0 && sendRet != AVERROR(EAGAIN) && sendRet != AVERROR_EOF) {
        return;
    }
    while (avcodec_receive_frame(d->ctx, d->frame) == 0) {
        int ch = d->frame->ch_layout.nb_channels;
        int sr = d->frame->sample_rate;
        if (ch <= 0 || sr <= 0 || d->frame->nb_samples <= 0) {
            av_frame_unref(d->frame);
            continue;
        }
        d->lastChannels = ch;
        d->lastSampleRate = sr;

        int bps = av_get_bytes_per_sample(d->outFmt);
        if (d->frame->format == d->outFmt) {
            size_t bytes = (size_t)d->frame->nb_samples * (size_t)ch * (size_t)bps;
            append_pcm(outBuf, outLen, outCap, d->frame->data[0], bytes);
        } else if (ensure_swr(d, d->frame) == 0) {
            int maxOut = swr_get_out_samples(d->swr, d->frame->nb_samples);
            if (maxOut > 0) {
                size_t need = (size_t)maxOut * (size_t)ch * (size_t)bps;
                if (*outLen + need > *outCap) {
                    size_t nc = *outCap > 0 ? *outCap : 32768;
                    while (nc < *outLen + need) nc *= 2;
                    uint8_t *nb = (uint8_t *)realloc(*outBuf, nc);
                    if (nb) {
                        *outBuf = nb;
                        *outCap = nc;
                    }
                }
                if (*outLen + need <= *outCap) {
                    uint8_t *dst[1] = {*outBuf + *outLen};
                    int got = swr_convert(d->swr, dst, maxOut,
                                          (const uint8_t **)d->frame->extended_data,
                                          d->frame->nb_samples);
                    if (got > 0) {
                        *outLen += (size_t)got * (size_t)ch * (size_t)bps;
                    }
                }
            }
        }
        av_frame_unref(d->frame);
    }
}

JNIEXPORT jlong JNICALL
Java_com_dreamplayer_app_TrueHdNative_nativeOpen(JNIEnv *env, jclass clazz,
                                                  jint outPcmEncoding,
                                                  jint initialSampleRate,
                                                  jint initialChannels) {
    (void)env; (void)clazz;
    const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_TRUEHD);
    if (!codec) {
        LOGE("truehd decoder unavailable");
        return 0;
    }
    TrueHdDec *d = (TrueHdDec *)calloc(1, sizeof(TrueHdDec));
    if (!d) return 0;
    d->codec = codec;
    d->outFmt = (outPcmEncoding == PCM_ENCODING_32BIT) ? AV_SAMPLE_FMT_S32 : AV_SAMPLE_FMT_S16;
    d->lastSampleRate = initialSampleRate > 0 ? initialSampleRate : 48000;
    d->lastChannels = initialChannels > 0 ? initialChannels : 6;
    d->pkt = av_packet_alloc();
    d->frame = av_frame_alloc();
    if (!d->pkt || !d->frame || truehd_open_codec(d) < 0) {
        truehd_free(d);
        return 0;
    }
    LOGI("opened truehd decoder: outFmt=%d init=%dHz/%dch",
         (int)d->outFmt, d->lastSampleRate, d->lastChannels);
    return (jlong)(intptr_t)d;
}

JNIEXPORT jbyteArray JNICALL
Java_com_dreamplayer_app_TrueHdNative_nativeDecode(JNIEnv *env, jclass clazz,
                                                    jlong handle, jbyteArray input,
                                                    jint length, jboolean reset,
                                                    jboolean isEos, jintArray outInfo) {
    (void)clazz;
    TrueHdDec *d = (TrueHdDec *)(intptr_t)handle;
    if (!d) return NULL;
    if (reset) {
        truehd_open_codec(d);
    }

    uint8_t *outBuf = NULL;
    size_t outLen = 0;
    size_t outCap = 0;

    if (input != NULL && length > 0) {
        jbyte *in = (*env)->GetByteArrayElements(env, input, NULL);
        if (!in) return NULL;
        const uint8_t *bytes = (const uint8_t *)in;
        int offset = 0;
        while (offset < length) {
            uint8_t *pktData = NULL;
            int pktSize = 0;
            int consumed = av_parser_parse2(
                d->parser, d->ctx, &pktData, &pktSize,
                bytes + offset, length - offset,
                AV_NOPTS_VALUE, AV_NOPTS_VALUE, 0);
            if (consumed < 0 || (consumed == 0 && pktSize == 0)) break;
            offset += consumed;
            if (pktSize > 0 && pktData) {
                decode_one_packet(d, pktData, pktSize, &outBuf, &outLen, &outCap);
            }
        }
        (*env)->ReleaseByteArrayElements(env, input, in, JNI_ABORT);
    }

    if (isEos) {
        uint8_t *pktData = NULL;
        int pktSize = 0;
        av_parser_parse2(d->parser, d->ctx, &pktData, &pktSize, NULL, 0,
                         AV_NOPTS_VALUE, AV_NOPTS_VALUE, 0);
        if (pktSize > 0 && pktData) {
            decode_one_packet(d, pktData, pktSize, &outBuf, &outLen, &outCap);
        }
        decode_one_packet(d, NULL, 0, &outBuf, &outLen, &outCap);
    }

    if (outInfo != NULL && (*env)->GetArrayLength(env, outInfo) >= 2) {
        jint info[2] = { d->lastChannels, d->lastSampleRate };
        (*env)->SetIntArrayRegion(env, outInfo, 0, 2, info);
    }

    if (outLen == 0) {
        free(outBuf);
        return (*env)->NewByteArray(env, 0);
    }
    jbyteArray res = (*env)->NewByteArray(env, (jsize)outLen);
    if (res) (*env)->SetByteArrayRegion(env, res, 0, (jsize)outLen, (const jbyte *)outBuf);
    free(outBuf);
    return res;
}

JNIEXPORT void JNICALL
Java_com_dreamplayer_app_TrueHdNative_nativeClose(JNIEnv *env, jclass clazz, jlong handle) {
    (void)env; (void)clazz;
    truehd_free((TrueHdDec *)(intptr_t)handle);
}
