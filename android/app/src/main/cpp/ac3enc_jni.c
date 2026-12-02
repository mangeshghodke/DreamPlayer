/*
 * ac3enc_jni.c - JNI wrapper around a minimal static FFmpeg build that
 * contains ONLY the AC3 encoder (tool/build_ffmpeg_ac3.sh). This is the same
 * encoder Kodi's CAEEncoderFFmpeg uses for "transcode to Dolby Digital"
 * (xbmc/cores/AudioEngine/Encoders/AEEncoderFFmpeg.cpp: avcodec_find_encoder(
 * AV_CODEC_ID_AC3), S32P planar input, 1536-sample frames).
 *
 * The resulting raw AC3 frames are IEC61937-packed in Kotlin
 * (Ac3Iec61937.kt, per IEC 61937-1 / Kodi's CAEPackIEC61937::PackAC3) and
 * written to an AudioTrack created with AudioFormat.ENCODING_IEC61937.
 */
#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <android/log.h>

#include <libavcodec/avcodec.h>
#include <libavutil/opt.h>

#define TAG "ac3enc"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

#define AC3_FRAME_SAMPLES 1536

typedef struct {
    const AVCodec *codec;
    AVCodecContext *ctx;
    AVFrame *frame;
    AVPacket *pkt;
    /* planar s32 FIFO: fifo[ch * fifoCap + sample] */
    int32_t *fifo;
    int fifoCap;       /* per-channel capacity in samples */
    int fifoSamples;   /* samples per channel currently buffered */
    int sampleRate;
    int channels;
    int bitRate;
    int frameSize;     /* encoder frame size in samples per channel */
} Ac3Enc;

static int ac3enc_open_codec(Ac3Enc *e) {
    if (e->ctx) avcodec_free_context(&e->ctx);
    e->ctx = avcodec_alloc_context3(e->codec);
    if (!e->ctx) return -1;
    e->ctx->sample_rate = e->sampleRate;
    e->ctx->bit_rate = e->bitRate;
    av_channel_layout_default(&e->ctx->ch_layout, e->channels);
    e->ctx->sample_fmt = AV_SAMPLE_FMT_S32P; /* ac3_fixed accepts S32P input */
    int open_ret = avcodec_open2(e->ctx, e->codec, NULL);
    if (open_ret < 0) {
        LOGE("avcodec_open2 failed err=%d (rate=%d ch=%d br=%d codec=%s)",
             open_ret, e->sampleRate, e->channels, e->bitRate, e->codec->name);
        return open_ret;
    }
    return 0;
}

static void ac3enc_close_ctx(Ac3Enc *e) {
    if (!e) return;
    if (e->ctx) avcodec_free_context(&e->ctx);
    if (e->frame) av_frame_free(&e->frame);
    if (e->pkt) av_packet_free(&e->pkt);
    free(e->fifo);
    free(e);
}

static void ac3enc_av_log_cb(void *avcl, int level, const char *fmt, va_list vl) {
    if (level > AV_LOG_DEBUG) return;
    char line[1024];
    vsnprintf(line, sizeof(line), fmt, vl);
    __android_log_print(level <= AV_LOG_ERROR ? ANDROID_LOG_ERROR
                        : level <= AV_LOG_WARNING ? ANDROID_LOG_WARN
                        : ANDROID_LOG_INFO, "ffmpeg", "%s", line);
}

JNIEXPORT jlong JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeOpen(JNIEnv *env, jclass clazz,
                                                jint sampleRate, jint channels,
                                                jint bitRate) {
    /* Route FFmpeg's av_log to Android logcat so the encoder's own validation
     * errors (e.g. "sample_fmt not supported") are visible. */
    av_log_set_level(AV_LOG_DEBUG);
    av_log_set_callback(ac3enc_av_log_cb);
    const AVCodec *codec = avcodec_find_encoder(AV_CODEC_ID_AC3);
    if (!codec) { LOGE("no AC3 encoder in this ffmpeg build"); return 0; }
    LOGI("found encoder: name=%s", codec->name);
    Ac3Enc *e = calloc(1, sizeof(Ac3Enc));
    if (!e) return 0;
    e->codec = codec;
    e->sampleRate = sampleRate;
    e->channels = channels;
    e->bitRate = bitRate;
    if (ac3enc_open_codec(e) < 0) {
        ac3enc_close_ctx(e);
        return 0;
    }
    e->frameSize = e->ctx->frame_size > 0 ? e->ctx->frame_size : AC3_FRAME_SAMPLES;
    e->frame = av_frame_alloc();
    e->pkt = av_packet_alloc();
    if (!e->frame || !e->pkt) { ac3enc_close_ctx(e); return 0; }
    e->frame->format = AV_SAMPLE_FMT_S32P;
    e->frame->nb_samples = e->frameSize;
    e->frame->sample_rate = sampleRate;
    av_channel_layout_copy(&e->frame->ch_layout, &e->ctx->ch_layout);
    if (av_frame_get_buffer(e->frame, 0) < 0) { ac3enc_close_ctx(e); return 0; }
    e->fifo = malloc((size_t)e->frameSize * channels * sizeof(int32_t));
    if (!e->fifo) { ac3enc_close_ctx(e); return 0; }
    e->fifoCap = e->frameSize;
    e->fifoSamples = 0;
    LOGI("opened: rate=%d ch=%d br=%d frameSize=%d", sampleRate, channels, bitRate, e->frameSize);
    return (jlong)(intptr_t)e;
}

/*
 * Feeds interleaved little-endian s16 PCM; returns concatenated raw AC3
 * frames (may be empty while the encoder buffers a partial frame).
 * Media3 outputs PCM16; ac3_fixed needs S32P, so we sign-extend here.
 */
JNIEXPORT jbyteArray JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeEncode(JNIEnv *env, jclass clazz,
                                                  jlong handle, jbyteArray pcm,
                                                  jint samplesPerChannel) {
    Ac3Enc *e = (Ac3Enc *)(intptr_t)handle;
    if (!e || !pcm) return NULL;
    jbyte *in = (*env)->GetByteArrayElements(env, pcm, NULL);
    if (!in) return NULL;

    /* grow the planar FIFO if needed */
    int needed = e->fifoSamples + samplesPerChannel;
    if (needed > e->fifoCap) {
        int newCap = e->fifoCap;
        while (newCap < needed) newCap *= 2;
        int32_t *nf = malloc((size_t)newCap * e->channels * sizeof(int32_t));
        if (nf) {
            for (int c = 0; c < e->channels; c++) {
                memcpy(nf + (size_t)c * newCap, e->fifo + (size_t)c * e->fifoCap,
                       (size_t)e->fifoSamples * sizeof(int32_t));
            }
            free(e->fifo);
            e->fifo = nf;
            e->fifoCap = newCap;
        }
    }
    /* de-interleave appended at the tail: fifo[ch * fifoCap + sample]
     * (interleaved s16 input → planar s32 output). FFmpeg's
     * AV_SAMPLE_FMT_S32P expects full-scale 32-bit signed integers, so
     * PCM16 must be shifted left by 16 (Kodi does the same). Without
     * this the encoder sees ~-96 dBFS input = effective silence. */
    for (int c = 0; c < e->channels; c++) {
        int32_t *dst = e->fifo + (size_t)c * e->fifoCap + e->fifoSamples;
        const int16_t *src = (const int16_t *)(in + c * 2);
        for (int i = 0; i < samplesPerChannel; i++) {
            dst[i] = (int32_t)((uint32_t)(uint16_t)src[(size_t)i * e->channels] << 16);
        }
    }
    e->fifoSamples += samplesPerChannel;

    /* encode whole frames, shifting each channel's FIFO down.
     * Output buffer sized dynamically: at 640 kbps each AC3 frame is
     * ~2560 bytes; a large handleBuffer call can produce many frames.
     * The old fixed 8192-byte buffer silently dropped frames beyond 3. */
    size_t written = 0;
    size_t maxFrames = (size_t)samplesPerChannel / (size_t)e->frameSize + 2;
    size_t outCap = maxFrames * 4096 + 8192; /* generous upper bound */
    uint8_t *out = (uint8_t *)malloc(outCap);
    if (!out) {
        (*env)->ReleaseByteArrayElements(env, pcm, in, JNI_ABORT);
        return NULL;
    }
    while (e->fifoSamples >= e->frameSize) {
        av_frame_make_writable(e->frame);
        for (int c = 0; c < e->channels; c++) {
            int32_t *src = e->fifo + (size_t)c * e->fifoCap;
            memcpy(e->frame->data[c], src, (size_t)e->frameSize * sizeof(int32_t));
            memmove(src, src + e->frameSize,
                    (size_t)(e->fifoSamples - e->frameSize) * sizeof(int32_t));
        }
        e->fifoSamples -= e->frameSize;
        if (avcodec_send_frame(e->ctx, e->frame) < 0) continue;
        while (avcodec_receive_packet(e->ctx, e->pkt) == 0) {
            if (written + (size_t)e->pkt->size <= outCap) {
                memcpy(out + written, e->pkt->data, e->pkt->size);
                written += (size_t)e->pkt->size;
            }
            av_packet_unref(e->pkt);
        }
    }
    (*env)->ReleaseByteArrayElements(env, pcm, in, JNI_ABORT);
    if (written == 0) { free(out); return NULL; }
    jbyteArray result = (*env)->NewByteArray(env, (jsize)written);
    if (result) (*env)->SetByteArrayRegion(env, result, 0, (jsize)written, (const jbyte *)out);
    free(out);
    return result;
}

JNIEXPORT void JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeFlush(JNIEnv *env, jclass clazz, jlong handle) {
    Ac3Enc *e = (Ac3Enc *)(intptr_t)handle;
    if (!e) return;
    /* ac3_fixed does not implement AV_CODEC_CAP_ENCODER_FLUSH, so sending
     * NULL puts it permanently into AVERROR_EOF. Reopening ctx resets MDCT
     * state cleanly on seek without leaving the encoder in EOF. */
    e->fifoSamples = 0;
    ac3enc_open_codec(e);
}

JNIEXPORT jbyteArray JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeDrain(JNIEnv *env, jclass clazz, jlong handle) {
    Ac3Enc *e = (Ac3Enc *)(intptr_t)handle;
    if (!e || !e->ctx) return NULL;
    uint8_t out[65536];
    size_t written = 0;
    if (avcodec_send_frame(e->ctx, NULL) == 0) {
        while (avcodec_receive_packet(e->ctx, e->pkt) == 0) {
            if (written + (size_t)e->pkt->size <= sizeof(out)) {
                memcpy(out + written, e->pkt->data, e->pkt->size);
                written += (size_t)e->pkt->size;
            }
            av_packet_unref(e->pkt);
        }
    }
    e->fifoSamples = 0;
    ac3enc_open_codec(e);
    if (written == 0) return NULL;
    jbyteArray result = (*env)->NewByteArray(env, (jsize)written);
    if (result) (*env)->SetByteArrayRegion(env, result, 0, (jsize)written, (const jbyte *)out);
    return result;
}

JNIEXPORT void JNICALL
Java_com_dreamplayer_app_Ac3Encoder_nativeClose(JNIEnv *env, jclass clazz, jlong handle) {
    ac3enc_close_ctx((Ac3Enc *)(intptr_t)handle);
}
