/*
 * ac3enc_jni.c - JNI wrapper around a minimal static FFmpeg build that
 * contains the AC3 encoder + libswresample (tool/build_ffmpeg_ac3.sh).
 * Matches Kodi's AEEncoderFFmpeg + ActiveAEResampleFFmpeg architecture:
 *   - Accepts any linear PCM depth (U8, S16LE/BE, S24LE/BE, S32LE/BE, Float32)
 *   - Accepts any input sample rate and resamples to target AC3 rate (32/44.1/48 kHz)
 *   - Properly downmixes 7.1 / >6ch via libswresample to AC3 5.1 (FL,FR,FC,LFE,BL,BR)
 *   - Outputs raw AC3 frames; IEC61937 packing (when needed) happens in Ac3Encoder.kt
 */
#include <jni.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <android/log.h>

#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>

#define TAG "ac3enc"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

#define AC3_FRAME_SAMPLES 1536
#define AC3_LIMITER_CEILING 0.891f
#define AC3_LIMITER_RELEASE_S 0.06f

/* Media3 C.ENCODING_PCM_* constants passed from Kotlin */
#define PCM_ENCODING_16BIT            2
#define PCM_ENCODING_8BIT             3
#define PCM_ENCODING_FLOAT            4
#define PCM_ENCODING_24BIT            21
#define PCM_ENCODING_32BIT            22
#define PCM_ENCODING_16BIT_BIG_ENDIAN 0x10000000
#define PCM_ENCODING_24BIT_BIG_ENDIAN 0x30000000
#define PCM_ENCODING_32BIT_BIG_ENDIAN 0x40000000

typedef struct {
    const AVCodec *codec;
    AVCodecContext *ctx;
    AVFrame *frame;
    AVPacket *pkt;
    SwrContext *swr;
    AVChannelLayout inLayout;
    AVChannelLayout outLayout;
    enum AVSampleFormat swrInFmt;
    int inEncoding;
    int inSampleRate;
    int inChannels;
    int inBytesPerSample;
    int outSampleRate;
    int outChannels;
    int bitRate;
    int frameSize;
    /* planar s32 FIFO: fifo[ch * fifoCap + sample] */
    int32_t *fifo;
    int fifoCap;
    int fifoSamples;
    /* scratch buffer for unpacking 24-bit or byte-swapped BE PCM */
    uint8_t *stageBuf;
    size_t stageCap;
    /* live volume amplification & per-group trims [front, center, surround, lfe] */
    pthread_mutex_t gainLock;
    float gainGroups[4];
    float limEnv;
    float limReleaseCoef;
} Ac3Enc;

static void set_ac3_out_layout(AVChannelLayout *layout, int channels) {
    uint64_t mask;
    switch (channels) {
        case 1:  mask = AV_CH_LAYOUT_MONO; break;
        case 2:  mask = AV_CH_LAYOUT_STEREO; break;
        case 3:  mask = AV_CH_LAYOUT_SURROUND; break;
        case 4:  mask = AV_CH_LAYOUT_QUAD; break;
        case 5:  mask = AV_CH_LAYOUT_5POINT0_BACK; break;
        case 6:
        default: mask = AV_CH_LAYOUT_5POINT1_BACK; break;
    }
    av_channel_layout_uninit(layout);
    av_channel_layout_from_mask(layout, mask);
}

static int ac3enc_open_codec(Ac3Enc *e) {
    if (e->ctx) avcodec_free_context(&e->ctx);
    e->ctx = avcodec_alloc_context3(e->codec);
    if (!e->ctx) return -1;
    e->ctx->sample_rate = e->outSampleRate;
    e->ctx->bit_rate = e->bitRate;
    av_channel_layout_copy(&e->ctx->ch_layout, &e->outLayout);
    e->ctx->sample_fmt = AV_SAMPLE_FMT_S32P; /* ac3_fixed accepts S32P input */
    int open_ret = avcodec_open2(e->ctx, e->codec, NULL);
    if (open_ret < 0) {
        LOGE("avcodec_open2 failed err=%d (rate=%d ch=%d br=%d codec=%s)",
             open_ret, e->outSampleRate, e->outChannels, e->bitRate, e->codec->name);
        return open_ret;
    }
    return 0;
}

static int ac3enc_init_swr(Ac3Enc *e) {
    if (e->swr) swr_free(&e->swr);
    int ret = swr_alloc_set_opts2(
        &e->swr,
        &e->outLayout, AV_SAMPLE_FMT_S32P, e->outSampleRate,
        &e->inLayout, e->swrInFmt, e->inSampleRate,
        0, NULL);
    if (ret < 0 || !e->swr) {
        LOGE("swr_alloc_set_opts2 failed err=%d", ret);
        return -1;
    }
    ret = swr_init(e->swr);
    if (ret < 0) {
        LOGE("swr_init failed err=%d", ret);
        swr_free(&e->swr);
        return ret;
    }
    return 0;
}

static void ac3enc_close_ctx(Ac3Enc *e) {
    if (!e) return;
    if (e->swr) swr_free(&e->swr);
    if (e->ctx) avcodec_free_context(&e->ctx);
    if (e->frame) av_frame_free(&e->frame);
    if (e->pkt) av_packet_free(&e->pkt);
    av_channel_layout_uninit(&e->inLayout);
    av_channel_layout_uninit(&e->outLayout);
    pthread_mutex_destroy(&e->gainLock);
    free(e->fifo);
    free(e->stageBuf);
    free(e);
}

static void ac3enc_av_log_cb(void *avcl, int level, const char *fmt, va_list vl) {
    (void)avcl;
    if (level > AV_LOG_WARNING) return;
    char line[1024];
    vsnprintf(line, sizeof(line), fmt, vl);
    __android_log_print(level <= AV_LOG_ERROR ? ANDROID_LOG_ERROR : ANDROID_LOG_WARN,
                        "ffmpeg", "%s", line);
}

static int grow_fifo(Ac3Enc *e, int needed) {
    if (needed <= e->fifoCap) return 0;
    int newCap = e->fifoCap > 0 ? e->fifoCap : AC3_FRAME_SAMPLES;
    while (newCap < needed) newCap *= 2;
    int32_t *nf = (int32_t *)malloc((size_t)newCap * (size_t)e->outChannels * sizeof(int32_t));
    if (!nf) return -1;
    for (int c = 0; c < e->outChannels; c++) {
        memcpy(nf + (size_t)c * (size_t)newCap,
               e->fifo + (size_t)c * (size_t)e->fifoCap,
               (size_t)e->fifoSamples * sizeof(int32_t));
    }
    free(e->fifo);
    e->fifo = nf;
    e->fifoCap = newCap;
    return 0;
}

static int append_packet(uint8_t **out, size_t *written, size_t *outCap, const uint8_t *data, size_t size) {
    if (*written + size > *outCap) {
        size_t newCap = *outCap > 0 ? *outCap : 8192;
        while (newCap < *written + size) newCap *= 2;
        uint8_t *nb = (uint8_t *)realloc(*out, newCap);
        if (!nb) return -1;
        *out = nb;
        *outCap = newCap;
    }
    memcpy(*out + *written, data, size);
    *written += size;
    return 0;
}

static void resolve_channel_gains(int outChannels, const float g[4], float chGains[6]) {
    for (int i = 0; i < 6; i++) chGains[i] = 1.0f;
    switch (outChannels) {
        case 1: chGains[0] = g[0]; break;
        case 2: chGains[0] = g[0]; chGains[1] = g[0]; break;
        case 3: chGains[0] = g[0]; chGains[1] = g[0]; chGains[2] = g[1]; break;
        case 4: chGains[0] = g[0]; chGains[1] = g[0]; chGains[2] = g[2]; chGains[3] = g[2]; break;
        case 5: chGains[0] = g[0]; chGains[1] = g[0]; chGains[2] = g[1]; chGains[3] = g[2]; chGains[4] = g[2]; break;
        case 6:
        default:
            chGains[0] = g[0]; chGains[1] = g[0];
            chGains[2] = g[1]; chGains[3] = g[3];
            chGains[4] = g[2]; chGains[5] = g[2];
            break;
    }
}

static void apply_gains_and_limiter(Ac3Enc *e) {
    float g[4];
    pthread_mutex_lock(&e->gainLock);
    memcpy(g, e->gainGroups, sizeof(g));
    pthread_mutex_unlock(&e->gainLock);

    float chGains[6];
    resolve_channel_gains(e->outChannels, g, chGains);

    int needDsp = 0;
    for (int c = 0; c < e->outChannels; c++) {
        if (fabsf(chGains[c] - 1.0f) > 1e-4f) {
            needDsp = 1;
            break;
        }
    }
    if (!needDsp) {
        e->limEnv = 1.0f;
        return;
    }

    int32_t *planes[6];
    for (int c = 0; c < e->outChannels; c++) {
        planes[c] = (int32_t *)e->frame->data[c];
    }
    float env = e->limEnv;
    const float rel = e->limReleaseCoef;
    const int n = e->frameSize;
    const int chCount = e->outChannels;

    for (int i = 0; i < n; i++) {
        float scaled[6];
        float peak = 0.0f;
        for (int c = 0; c < chCount; c++) {
            float v = ((float)planes[c][i] * (1.0f / 2147483648.0f)) * chGains[c];
            scaled[c] = v;
            float av = fabsf(v);
            if (av > peak) peak = av;
        }
        float target = (peak > AC3_LIMITER_CEILING) ? (AC3_LIMITER_CEILING / peak) : 1.0f;
        if (target < env) {
            env = target;
        } else {
            env += (target - env) * rel;
        }
        for (int c = 0; c < chCount; c++) {
            double out = (double)(scaled[c] * env) * 2147483647.0;
            if (out >= 2147483647.0) planes[c][i] = INT32_MAX;
            else if (out <= -2147483648.0) planes[c][i] = INT32_MIN;
            else planes[c][i] = (int32_t)lrint(out);
        }
    }
    e->limEnv = env;
}

static void encode_available_frames(Ac3Enc *e, uint8_t **out, size_t *written, size_t *outCap) {
    while (e->fifoSamples >= e->frameSize) {
        av_frame_make_writable(e->frame);
        for (int c = 0; c < e->outChannels; c++) {
            int32_t *src = e->fifo + (size_t)c * (size_t)e->fifoCap;
            memcpy(e->frame->data[c], src, (size_t)e->frameSize * sizeof(int32_t));
            memmove(src, src + e->frameSize,
                    (size_t)(e->fifoSamples - e->frameSize) * sizeof(int32_t));
        }
        e->fifoSamples -= e->frameSize;
        apply_gains_and_limiter(e);
        if (avcodec_send_frame(e->ctx, e->frame) < 0) continue;
        while (avcodec_receive_packet(e->ctx, e->pkt) == 0) {
            append_packet(out, written, outCap, e->pkt->data, (size_t)e->pkt->size);
            av_packet_unref(e->pkt);
        }
    }
}

static int map_pcm_encoding(int encoding, enum AVSampleFormat *fmt, int *bps) {
    switch (encoding) {
        case PCM_ENCODING_8BIT:
            *fmt = AV_SAMPLE_FMT_U8; *bps = 1; return 0;
        case PCM_ENCODING_16BIT:
        case PCM_ENCODING_16BIT_BIG_ENDIAN:
            *fmt = AV_SAMPLE_FMT_S16; *bps = 2; return 0;
        case PCM_ENCODING_24BIT:
        case PCM_ENCODING_24BIT_BIG_ENDIAN:
            *fmt = AV_SAMPLE_FMT_S32; *bps = 3; return 0;
        case PCM_ENCODING_32BIT:
        case PCM_ENCODING_32BIT_BIG_ENDIAN:
            *fmt = AV_SAMPLE_FMT_S32; *bps = 4; return 0;
        case PCM_ENCODING_FLOAT:
            *fmt = AV_SAMPLE_FMT_FLT; *bps = 4; return 0;
        default:
            return -1;
    }
}

static const uint8_t *prepare_input_for_swr(Ac3Enc *e, const uint8_t *in, size_t totalSamples) {
    if (e->inEncoding == PCM_ENCODING_8BIT ||
        e->inEncoding == PCM_ENCODING_16BIT ||
        e->inEncoding == PCM_ENCODING_32BIT ||
        e->inEncoding == PCM_ENCODING_FLOAT) {
        return in;
    }

    size_t outBytes = totalSamples * (size_t)av_get_bytes_per_sample(e->swrInFmt);
    if (outBytes > e->stageCap) {
        uint8_t *nb = (uint8_t *)realloc(e->stageBuf, outBytes);
        if (!nb) return NULL;
        e->stageBuf = nb;
        e->stageCap = outBytes;
    }

    if (e->inEncoding == PCM_ENCODING_16BIT_BIG_ENDIAN) {
        int16_t *dst = (int16_t *)e->stageBuf;
        for (size_t i = 0; i < totalSamples; i++) {
            const uint8_t *p = in + i * 2;
            dst[i] = (int16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
        }
    } else if (e->inEncoding == PCM_ENCODING_24BIT) {
        int32_t *dst = (int32_t *)e->stageBuf;
        for (size_t i = 0; i < totalSamples; i++) {
            const uint8_t *p = in + i * 3;
            uint32_t v = ((uint32_t)p[0] << 8) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 24);
            dst[i] = (int32_t)v;
        }
    } else if (e->inEncoding == PCM_ENCODING_24BIT_BIG_ENDIAN) {
        int32_t *dst = (int32_t *)e->stageBuf;
        for (size_t i = 0; i < totalSamples; i++) {
            const uint8_t *p = in + i * 3;
            uint32_t v = ((uint32_t)p[2] << 8) | ((uint32_t)p[1] << 16) | ((uint32_t)p[0] << 24);
            dst[i] = (int32_t)v;
        }
    } else if (e->inEncoding == PCM_ENCODING_32BIT_BIG_ENDIAN) {
        int32_t *dst = (int32_t *)e->stageBuf;
        for (size_t i = 0; i < totalSamples; i++) {
            const uint8_t *p = in + i * 4;
            uint32_t v = ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
                         ((uint32_t)p[2] << 8) | (uint32_t)p[3];
            dst[i] = (int32_t)v;
        }
    }
    return e->stageBuf;
}

JNIEXPORT jlong JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeOpen(JNIEnv *env, jclass clazz,
                                                jint inSampleRate, jint inChannels,
                                                jint inEncoding, jint outSampleRate,
                                                jint outChannels, jint bitRate) {
    (void)env; (void)clazz;
    av_log_set_level(AV_LOG_WARNING);
    av_log_set_callback(ac3enc_av_log_cb);

    enum AVSampleFormat swrInFmt;
    int bps = 0;
    if (map_pcm_encoding(inEncoding, &swrInFmt, &bps) < 0) {
        LOGE("unsupported input PCM encoding=%d", inEncoding);
        return 0;
    }

    const AVCodec *codec = avcodec_find_encoder(AV_CODEC_ID_AC3);
    if (!codec) { LOGE("no AC3 encoder in this ffmpeg build"); return 0; }

    Ac3Enc *e = (Ac3Enc *)calloc(1, sizeof(Ac3Enc));
    if (!e) return 0;
    pthread_mutex_init(&e->gainLock, NULL);
    for (int i = 0; i < 4; i++) e->gainGroups[i] = 1.0f;
    e->limEnv = 1.0f;
    e->limReleaseCoef = (outSampleRate > 0)
        ? (1.0f - expf(-1.0f / (AC3_LIMITER_RELEASE_S * (float)outSampleRate)))
        : 0.0f;
    e->codec = codec;
    e->inEncoding = inEncoding;
    e->swrInFmt = swrInFmt;
    e->inBytesPerSample = bps;
    e->inSampleRate = inSampleRate;
    e->inChannels = inChannels;
    e->outSampleRate = outSampleRate;
    e->outChannels = outChannels > 6 ? 6 : (outChannels < 1 ? 1 : outChannels);
    e->bitRate = bitRate;

    if (inChannels <= 8) {
        av_channel_layout_default(&e->inLayout, inChannels);
    }
    if (e->inLayout.nb_channels != inChannels) {
        av_channel_layout_uninit(&e->inLayout);
        e->inLayout.order = AV_CHANNEL_ORDER_UNSPEC;
        e->inLayout.nb_channels = inChannels;
    }
    set_ac3_out_layout(&e->outLayout, e->outChannels);

    if (ac3enc_open_codec(e) < 0) {
        ac3enc_close_ctx(e);
        return 0;
    }
    if (ac3enc_init_swr(e) < 0) {
        ac3enc_close_ctx(e);
        return 0;
    }

    e->frameSize = e->ctx->frame_size > 0 ? e->ctx->frame_size : AC3_FRAME_SAMPLES;
    e->frame = av_frame_alloc();
    e->pkt = av_packet_alloc();
    if (!e->frame || !e->pkt) { ac3enc_close_ctx(e); return 0; }
    e->frame->format = AV_SAMPLE_FMT_S32P;
    e->frame->nb_samples = e->frameSize;
    e->frame->sample_rate = e->outSampleRate;
    av_channel_layout_copy(&e->frame->ch_layout, &e->ctx->ch_layout);
    if (av_frame_get_buffer(e->frame, 0) < 0) { ac3enc_close_ctx(e); return 0; }

    e->fifo = (int32_t *)malloc((size_t)e->frameSize * (size_t)e->outChannels * sizeof(int32_t));
    if (!e->fifo) { ac3enc_close_ctx(e); return 0; }
    e->fifoCap = e->frameSize;
    e->fifoSamples = 0;
    LOGI("opened: in=%dHz/%dch/enc=%d -> out=%dHz/%dch br=%d frameSize=%d",
         inSampleRate, inChannels, inEncoding, outSampleRate, e->outChannels, bitRate, e->frameSize);
    return (jlong)(intptr_t)e;
}

JNIEXPORT jbyteArray JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeEncode(JNIEnv *env, jclass clazz,
                                                  jlong handle, jbyteArray pcm,
                                                  jint samplesPerChannel) {
    (void)clazz;
    Ac3Enc *e = (Ac3Enc *)(intptr_t)handle;
    if (!e || !pcm || samplesPerChannel <= 0) return NULL;
    jsize pcmLen = (*env)->GetArrayLength(env, pcm);
    size_t expectedBytes = (size_t)samplesPerChannel * (size_t)e->inChannels * (size_t)e->inBytesPerSample;
    if ((size_t)pcmLen < expectedBytes) return NULL;

    jbyte *in = (*env)->GetByteArrayElements(env, pcm, NULL);
    if (!in) return NULL;

    const uint8_t *swrIn = prepare_input_for_swr(e, (const uint8_t *)in,
                                                 (size_t)samplesPerChannel * (size_t)e->inChannels);
    if (!swrIn) {
        (*env)->ReleaseByteArrayElements(env, pcm, in, JNI_ABORT);
        return NULL;
    }

    int outMax = swr_get_out_samples(e->swr, samplesPerChannel);
    if (outMax < 0 || grow_fifo(e, e->fifoSamples + outMax) < 0) {
        (*env)->ReleaseByteArrayElements(env, pcm, in, JNI_ABORT);
        return NULL;
    }

    uint8_t *dstPtrs[6] = {NULL};
    for (int c = 0; c < e->outChannels; c++) {
        dstPtrs[c] = (uint8_t *)(e->fifo + (size_t)c * (size_t)e->fifoCap + e->fifoSamples);
    }
    const uint8_t *srcArr[1] = {swrIn};
    int got = swr_convert(e->swr, dstPtrs, outMax, srcArr, samplesPerChannel);
    (*env)->ReleaseByteArrayElements(env, pcm, in, JNI_ABORT);
    if (got < 0) {
        LOGE("swr_convert failed err=%d", got);
        return NULL;
    }
    e->fifoSamples += got;

    size_t outCap = (size_t)(e->fifoSamples / e->frameSize + 2) * 4096;
    size_t written = 0;
    uint8_t *out = (uint8_t *)malloc(outCap);
    if (!out) return NULL;

    encode_available_frames(e, &out, &written, &outCap);
    if (written == 0) { free(out); return NULL; }
    jbyteArray result = (*env)->NewByteArray(env, (jsize)written);
    if (result) (*env)->SetByteArrayRegion(env, result, 0, (jsize)written, (const jbyte *)out);
    free(out);
    return result;
}

JNIEXPORT void JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeFlush(JNIEnv *env, jclass clazz, jlong handle) {
    (void)env; (void)clazz;
    Ac3Enc *e = (Ac3Enc *)(intptr_t)handle;
    if (!e) return;
    /* ac3_fixed does not implement AV_CODEC_CAP_ENCODER_FLUSH, so sending
     * NULL puts it permanently into AVERROR_EOF. Reopening ctx resets MDCT
     * state cleanly on seek without leaving the encoder in EOF. */
    e->fifoSamples = 0;
    e->limEnv = 1.0f;
    ac3enc_init_swr(e);
    ac3enc_open_codec(e);
}

JNIEXPORT jbyteArray JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeDrain(JNIEnv *env, jclass clazz, jlong handle) {
    (void)clazz;
    Ac3Enc *e = (Ac3Enc *)(intptr_t)handle;
    if (!e || !e->ctx) return NULL;

    size_t outCap = 16384;
    size_t written = 0;
    uint8_t *out = (uint8_t *)malloc(outCap);
    if (!out) return NULL;

    /* Flush buffered samples inside libswresample first. */
    if (e->swr) {
        int outMax = swr_get_out_samples(e->swr, 0);
        if (outMax > 0 && grow_fifo(e, e->fifoSamples + outMax) == 0) {
            uint8_t *dstPtrs[6] = {NULL};
            for (int c = 0; c < e->outChannels; c++) {
                dstPtrs[c] = (uint8_t *)(e->fifo + (size_t)c * (size_t)e->fifoCap + e->fifoSamples);
            }
            int got = swr_convert(e->swr, dstPtrs, outMax, NULL, 0);
            if (got > 0) e->fifoSamples += got;
        }
    }

    encode_available_frames(e, &out, &written, &outCap);

    /* Pad partial tail frame with zeros so final audio at EOS is not dropped. */
    if (e->fifoSamples > 0 && grow_fifo(e, e->frameSize) == 0) {
        int pad = e->frameSize - e->fifoSamples;
        for (int c = 0; c < e->outChannels; c++) {
            memset(e->fifo + (size_t)c * (size_t)e->fifoCap + e->fifoSamples, 0,
                   (size_t)pad * sizeof(int32_t));
        }
        e->fifoSamples = e->frameSize;
        encode_available_frames(e, &out, &written, &outCap);
    }

    if (avcodec_send_frame(e->ctx, NULL) == 0) {
        while (avcodec_receive_packet(e->ctx, e->pkt) == 0) {
            append_packet(&out, &written, &outCap, e->pkt->data, (size_t)e->pkt->size);
            av_packet_unref(e->pkt);
        }
    }

    e->fifoSamples = 0;
    e->limEnv = 1.0f;
    ac3enc_init_swr(e);
    ac3enc_open_codec(e);

    if (written == 0) { free(out); return NULL; }
    jbyteArray result = (*env)->NewByteArray(env, (jsize)written);
    if (result) (*env)->SetByteArrayRegion(env, result, 0, (jsize)written, (const jbyte *)out);
    free(out);
    return result;
}

JNIEXPORT void JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeSetGains(JNIEnv *env, jclass clazz,
                                                   jlong handle, jfloat frontGain,
                                                   jfloat centerGain, jfloat surroundGain,
                                                   jfloat lfeGain) {
    (void)env; (void)clazz;
    Ac3Enc *e = (Ac3Enc *)(intptr_t)handle;
    if (!e) return;
    pthread_mutex_lock(&e->gainLock);
    e->gainGroups[0] = frontGain < 0.0f ? 0.0f : frontGain;
    e->gainGroups[1] = centerGain < 0.0f ? 0.0f : centerGain;
    e->gainGroups[2] = surroundGain < 0.0f ? 0.0f : surroundGain;
    e->gainGroups[3] = lfeGain < 0.0f ? 0.0f : lfeGain;
    pthread_mutex_unlock(&e->gainLock);
}

JNIEXPORT void JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeClose(JNIEnv *env, jclass clazz, jlong handle) {
    (void)env; (void)clazz;
    ac3enc_close_ctx((Ac3Enc *)(intptr_t)handle);
}
