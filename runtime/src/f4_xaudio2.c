/* Native CoreAudio / COM-ABI XAudio2 + X3DAudio engine backed by Rust spatial audio mixer
 * (`f4_audio_mix_3d_stereo`) and macOS CoreAudio AudioUnit output. */
#include "f4_runtime.h"

#include <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define F4_XA2_MAX_VOICES 64
#define F4_XA2_MAX_QUEUED 32
#define F4_XA2_SAMPLE_RATE 48000

/* Windows WAVEFORMATEX prefix */
typedef struct F4WaveFormatEx {
    uint16_t wFormatTag;      /* 1 = PCM, 3 = IEEE_FLOAT */
    uint16_t nChannels;
    uint32_t nSamplesPerSec;
    uint32_t nAvgBytesPerSec;
    uint16_t nBlockAlign;
    uint16_t wBitsPerSample;
    uint16_t cbSize;
} F4WaveFormatEx;

/* Windows XAUDIO2_BUFFER */
typedef struct F4XAudio2Buffer {
    uint32_t Flags;
    uint32_t AudioBytes;
    const uint8_t *pAudioData;
    uint32_t PlayBegin;
    uint32_t PlayLength;
    uint32_t LoopBegin;
    uint32_t LoopLength;
    uint32_t LoopCount;
    void *pContext;
} F4XAudio2Buffer;

/* Windows XAUDIO2_VOICE_STATE */
typedef struct F4XAudio2VoiceState {
    void *pCurrentBufferContext;
    uint32_t BuffersQueued;
    uint64_t SamplesPlayed;
} F4XAudio2VoiceState;

typedef struct F4QueuedChunk {
    float *samples;       /* Interleaved float stereo/mono normalized [-1, 1] */
    uint32_t frame_count;
    uint32_t frame_pos;
    uint32_t channels;
    void *context;
} F4QueuedChunk;

typedef struct F4XA2SourceVoice {
    void **vtbl;
    int active;
    int playing;
    float volume;
    float pan_l;
    float pan_r;
    float freq_ratio;
    uint32_t channels;
    uint32_t sample_rate;
    uint16_t bits_per_sample;
    uint16_t format_tag;
    uint64_t samples_played;
    F4QueuedChunk queue[F4_XA2_MAX_QUEUED];
    uint32_t q_head;
    uint32_t q_tail;
    uint32_t q_count;
} F4XA2SourceVoice;

typedef struct F4XA2MasteringVoice {
    void **vtbl;
    uint32_t channels;
    uint32_t sample_rate;
    float volume;
} F4XA2MasteringVoice;

typedef struct F4XA2Engine {
    void **vtbl;
    _Atomic uint32_t ref_count;
    int running;
    F4XA2MasteringVoice *master;
} F4XA2Engine;

static pthread_mutex_t g_audio_mu = PTHREAD_MUTEX_INITIALIZER;
static int g_audio_ready = 0;
static float g_master_volume = 1.0f;
static F4XA2SourceVoice *g_voices[F4_XA2_MAX_VOICES];
static AudioUnit g_output_unit = NULL;
static int g_output_running = 0;

static void *g_xa2_vtbl[20];
static void *g_mv_vtbl[24];
static void *g_sv_vtbl[32];
static int g_xa2_vtbl_init = 0;

/* Real-time lock-guarded stereo mixer pulling all playing IXAudio2SourceVoices */
uint32_t f4_xaudio2_mix_frames(float *out_interleaved_lr, uint32_t frame_count) {
    if (!out_interleaved_lr || frame_count == 0) return 0;
    memset(out_interleaved_lr, 0, (size_t)frame_count * 2 * sizeof(float));

    pthread_mutex_lock(&g_audio_mu);
    uint32_t mixed_any = 0;
    float master_g = g_master_volume;

    for (int vi = 0; vi < F4_XA2_MAX_VOICES; ++vi) {
        F4XA2SourceVoice *v = g_voices[vi];
        if (!v || !v->active || !v->playing || v->q_count == 0) continue;

        uint32_t written = 0;
        while (written < frame_count && v->q_count > 0) {
            F4QueuedChunk *c = &v->queue[v->q_head];
            uint32_t avail = c->frame_count - c->frame_pos;
            uint32_t take = frame_count - written;
            if (take > avail) take = avail;

            float gl = v->volume * v->pan_l * master_g;
            float gr = v->volume * v->pan_r * master_g;
            if (c->channels == 1) {
                for (uint32_t i = 0; i < take; ++i) {
                    float s = c->samples[c->frame_pos + i];
                    out_interleaved_lr[(written + i) * 2 + 0] += s * gl;
                    out_interleaved_lr[(written + i) * 2 + 1] += s * gr;
                }
            } else {
                for (uint32_t i = 0; i < take; ++i) {
                    uint32_t si = (c->frame_pos + i) * c->channels;
                    out_interleaved_lr[(written + i) * 2 + 0] += c->samples[si + 0] * gl;
                    out_interleaved_lr[(written + i) * 2 + 1] += c->samples[si + 1] * gr;
                }
            }
            c->frame_pos += take;
            v->samples_played += take;
            written += take;
            if (take > 0) mixed_any = frame_count;

            if (c->frame_pos >= c->frame_count) {
                f4_rust_free(c->samples);
                c->samples = NULL;
                v->q_head = (v->q_head + 1) % F4_XA2_MAX_QUEUED;
                v->q_count--;
            }
        }
    }
    pthread_mutex_unlock(&g_audio_mu);

    /* Soft limiter preventing digital clipping */
    for (uint32_t i = 0; i < frame_count * 2; ++i) {
        if (out_interleaved_lr[i] > 1.0f) out_interleaved_lr[i] = 1.0f;
        else if (out_interleaved_lr[i] < -1.0f) out_interleaved_lr[i] = -1.0f;
    }
    return mixed_any;
}

static OSStatus coreaudio_render_cb(
    void *inRefCon,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData
) {
    (void)inRefCon; (void)ioActionFlags; (void)inTimeStamp; (void)inBusNumber;
    if (!ioData || ioData->mNumberBuffers == 0 || inNumberFrames == 0) return noErr;
    float *dst = (float *)ioData->mBuffers[0].mData;
    if (dst) {
        f4_xaudio2_mix_frames(dst, (uint32_t)inNumberFrames);
    }
    return noErr;
}

static void start_coreaudio_output_if_available(void) {
    if (g_output_running) return;
    if (getenv("MACFO4_HEADLESS_AUDIO")) return;

    AudioComponentDescription desc;
    memset(&desc, 0, sizeof(desc));
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_DefaultOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;
    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    if (!comp) return;

    AudioUnit au = NULL;
    if (AudioComponentInstanceNew(comp, &au) != noErr || !au) return;

    AudioStreamBasicDescription fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = (Float64)F4_XA2_SAMPLE_RATE;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel = 32;
    fmt.mBytesPerFrame = 8;
    fmt.mBytesPerPacket = 8;
    AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, sizeof(fmt));

    AURenderCallbackStruct cb;
    cb.inputProc = coreaudio_render_cb;
    cb.inputProcRefCon = NULL;
    AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof(cb));

    if (AudioUnitInitialize(au) == noErr && AudioOutputUnitStart(au) == noErr) {
        g_output_unit = au;
        g_output_running = 1;
    } else {
        AudioComponentInstanceDispose(au);
    }
}

/* ---- COM-ABI IXAudio2SourceVoice methods ---- */
static int32_t xa2_stub_ok(void *self) { (void)self; return 0; }

static void sv_set_volume(void *self, float vol, uint32_t op_set) {
    (void)op_set;
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (v) v->volume = vol;
}

static void sv_get_volume(void *self, float *out_vol) {
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (v && out_vol) *out_vol = v->volume;
}

static int32_t sv_set_output_matrix(void *self, void *dst_voice, uint32_t src_ch, uint32_t dst_ch, const float *matrix, uint32_t op_set) {
    (void)dst_voice; (void)src_ch; (void)op_set;
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (v && matrix && dst_ch >= 2) {
        pthread_mutex_lock(&g_audio_mu);
        v->pan_l = matrix[0];
        v->pan_r = matrix[1];
        pthread_mutex_unlock(&g_audio_mu);
    }
    return 0;
}

static void sv_destroy(void *self) {
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (!v) return;
    pthread_mutex_lock(&g_audio_mu);
    for (int i = 0; i < F4_XA2_MAX_VOICES; ++i) {
        if (g_voices[i] == v) g_voices[i] = NULL;
    }
    while (v->q_count > 0) {
        f4_rust_free(v->queue[v->q_head].samples);
        v->q_head = (v->q_head + 1) % F4_XA2_MAX_QUEUED;
        v->q_count--;
    }
    pthread_mutex_unlock(&g_audio_mu);
    f4_rust_free(v);
}

static int32_t sv_start(void *self, uint32_t flags, uint32_t op_set) {
    (void)flags; (void)op_set;
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (v) v->playing = 1;
    return 0;
}

static int32_t sv_stop(void *self, uint32_t flags, uint32_t op_set) {
    (void)flags; (void)op_set;
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (v) v->playing = 0;
    return 0;
}

static int32_t sv_submit_buffer(void *self, const F4XAudio2Buffer *buf, const void *wmwa) {
    (void)wmwa;
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (!v || !buf || !buf->pAudioData || buf->AudioBytes == 0) return (int32_t)0x80070057u;

    uint32_t ch = v->channels > 0 ? v->channels : 1;
    uint32_t bps = v->bits_per_sample > 0 ? v->bits_per_sample : 16;
    uint32_t bytes_per_frame = ch * (bps / 8);
    if (bytes_per_frame == 0) return (int32_t)0x80070057u;
    uint32_t frames = buf->AudioBytes / bytes_per_frame;
    if (frames == 0) return 0;

    float *fbuf = (float *)f4_rust_alloc((size_t)frames * ch * sizeof(float));
    if (!fbuf) return (int32_t)0x8007000Eu;

    if (v->format_tag == 3 && bps == 32) {
        memcpy(fbuf, buf->pAudioData, (size_t)frames * ch * sizeof(float));
    } else if (bps == 16) {
        const int16_t *s16 = (const int16_t *)buf->pAudioData;
        for (uint32_t i = 0; i < frames * ch; ++i) {
            fbuf[i] = (float)s16[i] / 32768.0f;
        }
    } else {
        for (uint32_t i = 0; i < frames * ch; ++i) {
            fbuf[i] = ((float)buf->pAudioData[i] - 128.0f) / 128.0f;
        }
    }

    pthread_mutex_lock(&g_audio_mu);
    if (v->q_count >= F4_XA2_MAX_QUEUED) {
        pthread_mutex_unlock(&g_audio_mu);
        f4_rust_free(fbuf);
        return (int32_t)0x88960001u;
    }
    F4QueuedChunk *slot = &v->queue[v->q_tail];
    slot->samples = fbuf;
    slot->frame_count = frames;
    slot->frame_pos = 0;
    slot->channels = ch;
    slot->context = buf->pContext;
    v->q_tail = (v->q_tail + 1) % F4_XA2_MAX_QUEUED;
    v->q_count++;
    pthread_mutex_unlock(&g_audio_mu);
    return 0;
}

static int32_t sv_flush(void *self) {
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (!v) return 0;
    pthread_mutex_lock(&g_audio_mu);
    while (v->q_count > 0) {
        f4_rust_free(v->queue[v->q_head].samples);
        v->q_head = (v->q_head + 1) % F4_XA2_MAX_QUEUED;
        v->q_count--;
    }
    pthread_mutex_unlock(&g_audio_mu);
    return 0;
}

static void sv_get_state(void *self, F4XAudio2VoiceState *st, uint32_t flags) {
    (void)flags;
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (!v || !st) return;
    pthread_mutex_lock(&g_audio_mu);
    st->BuffersQueued = v->q_count;
    st->SamplesPlayed = v->samples_played;
    st->pCurrentBufferContext = v->q_count > 0 ? v->queue[v->q_head].context : NULL;
    pthread_mutex_unlock(&g_audio_mu);
}

static int32_t sv_set_freq(void *self, float ratio, uint32_t op_set) {
    (void)op_set;
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)self;
    if (v) v->freq_ratio = ratio;
    return 0;
}

/* ---- COM-ABI IXAudio2MasteringVoice methods ---- */
static void mv_set_volume(void *self, float vol, uint32_t op_set) {
    (void)op_set;
    F4XA2MasteringVoice *m = (F4XA2MasteringVoice *)self;
    if (m) m->volume = vol;
    g_master_volume = vol;
}

static void mv_get_volume(void *self, float *out_vol) {
    F4XA2MasteringVoice *m = (F4XA2MasteringVoice *)self;
    if (out_vol) *out_vol = m ? m->volume : g_master_volume;
}

static void mv_destroy(void *self) {
    f4_rust_free(self);
}

/* ---- COM-ABI IXAudio2 methods ---- */
static int32_t xa2_qi(void *self, const void *riid, void **ppv) {
    (void)riid;
    if (!ppv) return (int32_t)0x80070057u;
    atomic_fetch_add(&((F4XA2Engine *)self)->ref_count, 1);
    *ppv = self;
    return 0;
}

static uint32_t xa2_addref(void *self) {
    return atomic_fetch_add(&((F4XA2Engine *)self)->ref_count, 1) + 1;
}

static uint32_t xa2_release(void *self) {
    F4XA2Engine *e = (F4XA2Engine *)self;
    if (!e) return 0;
    uint32_t prev = atomic_fetch_sub(&e->ref_count, 1);
    if (prev <= 1) {
        f4_rust_free(e);
        return 0;
    }
    return prev - 1;
}

static int32_t xa2_create_source_voice(
    void *self, void **pp_voice, const F4WaveFormatEx *fmt,
    uint32_t flags, float max_freq, void *cb, const void *sends, const void *effects
) {
    (void)self; (void)flags; (void)max_freq; (void)cb; (void)sends; (void)effects;
    if (!pp_voice) return (int32_t)0x80070057u;
    F4XA2SourceVoice *v = (F4XA2SourceVoice *)f4_rust_calloc(1, sizeof(F4XA2SourceVoice));
    if (!v) return (int32_t)0x8007000Eu;
    v->vtbl = g_sv_vtbl;
    v->active = 1;
    v->volume = 1.0f;
    v->pan_l = 1.0f;
    v->pan_r = 1.0f;
    v->freq_ratio = 1.0f;
    v->channels = (fmt && fmt->nChannels > 0) ? fmt->nChannels : 1;
    v->sample_rate = (fmt && fmt->nSamplesPerSec > 0) ? fmt->nSamplesPerSec : F4_XA2_SAMPLE_RATE;
    v->bits_per_sample = (fmt && fmt->wBitsPerSample > 0) ? fmt->wBitsPerSample : 16;
    v->format_tag = fmt ? fmt->wFormatTag : 1;

    pthread_mutex_lock(&g_audio_mu);
    for (int i = 0; i < F4_XA2_MAX_VOICES; ++i) {
        if (!g_voices[i]) { g_voices[i] = v; break; }
    }
    pthread_mutex_unlock(&g_audio_mu);
    *pp_voice = v;
    return 0;
}

static int32_t xa2_get_device_count(void *self, uint32_t *out_count) {
    (void)self;
    if (!out_count) return (int32_t)0x80070057u;
    *out_count = 1;
    return 0;
}

static int32_t xa2_get_device_details(void *self, uint32_t index, void *details_raw) {
    (void)self;
    if (!details_raw || index > 0) return (int32_t)0x80070057u;
    uint8_t *d = (uint8_t *)details_raw;
    memset(d, 0, 0x430);
    /* UTF-16LE DeviceID ("MacFO4") and DisplayName ("Apple CoreAudio") */
    static const uint16_t kDevId[] = { 'M','a','c','F','O','4', 0 };
    static const uint16_t kDisp[]  = { 'A','p','p','l','e',' ','C','o','r','e','A','u','d','i','o', 0 };
    memcpy(d + 0x000, kDevId, sizeof(kDevId));
    memcpy(d + 0x200, kDisp, sizeof(kDisp));
    *(uint32_t *)(d + 0x400) = 0x0Fu; /* GlobalDefaultDevice | DefaultGameDevice (8) */
    /* WAVEFORMATEXTENSIBLE OutputFormat (MSVC layout matching f4_decomp 0x141af4b90): */
    *(uint16_t *)(d + 0x404) = 0xFFFEu;          /* wFormatTag = WAVE_FORMAT_EXTENSIBLE */
    *(uint16_t *)(d + 0x406) = 2u;               /* nChannels = 2 (stereo) */
    *(uint32_t *)(d + 0x408) = F4_XA2_SAMPLE_RATE; /* nSamplesPerSec = 48000 */
    *(uint32_t *)(d + 0x40C) = F4_XA2_SAMPLE_RATE * 8u; /* nAvgBytesPerSec */
    *(uint16_t *)(d + 0x410) = 8u;               /* nBlockAlign */
    *(uint16_t *)(d + 0x412) = 32u;              /* wBitsPerSample */
    *(uint16_t *)(d + 0x414) = 22u;              /* cbSize */
    *(uint16_t *)(d + 0x418) = 32u;              /* Samples.wValidBitsPerSample */
    *(uint32_t *)(d + 0x41C) = 3u;               /* dwChannelMask = SPEAKER_FRONT_LEFT | SPEAKER_FRONT_RIGHT */
    return 0;
}

static int32_t xa2_initialize(void *self, uint32_t flags, uint32_t processor) {
    (void)self; (void)flags; (void)processor;
    return 0;
}

static int32_t xa2_create_submix_voice(
    void *self, void **pp_voice, uint32_t in_ch, uint32_t in_sr,
    uint32_t flags, uint32_t stage, const void *sends, const void *effects
) {
    (void)self; (void)flags; (void)stage; (void)sends; (void)effects;
    if (!pp_voice) return (int32_t)0x80070057u;
    F4XA2MasteringVoice *sub = (F4XA2MasteringVoice *)f4_rust_calloc(1, sizeof(F4XA2MasteringVoice));
    if (!sub) return (int32_t)0x8007000Eu;
    sub->vtbl = g_mv_vtbl;
    sub->channels = in_ch ? in_ch : 2;
    sub->sample_rate = in_sr ? in_sr : F4_XA2_SAMPLE_RATE;
    sub->volume = 1.0f;
    *pp_voice = sub;
    return 0;
}

static int32_t xa2_create_mastering_voice(
    void *self, void **pp_voice, uint32_t in_ch, uint32_t in_sr,
    uint32_t flags, uint32_t dev_index, const void *effects
) {
    (void)flags; (void)dev_index; (void)effects;
    F4XA2Engine *e = (F4XA2Engine *)self;
    if (!pp_voice) return (int32_t)0x80070057u;
    F4XA2MasteringVoice *m = (F4XA2MasteringVoice *)f4_rust_calloc(1, sizeof(F4XA2MasteringVoice));
    if (!m) return (int32_t)0x8007000Eu;
    m->vtbl = g_mv_vtbl;
    m->channels = in_ch ? in_ch : 2;
    m->sample_rate = in_sr ? in_sr : F4_XA2_SAMPLE_RATE;
    m->volume = g_master_volume;
    if (e) e->master = m;
    start_coreaudio_output_if_available();
    *pp_voice = m;
    return 0;
}

static int32_t xa2_start_engine(void *self) {
    F4XA2Engine *e = (F4XA2Engine *)self;
    if (e) e->running = 1;
    start_coreaudio_output_if_available();
    return 0;
}

static void xa2_stop_engine(void *self) {
    F4XA2Engine *e = (F4XA2Engine *)self;
    if (e) e->running = 0;
}

static void *g_xapo_vtbl[16];
static uint32_t xapo_addref(void *self) { (void)self; return 2; }
static uint32_t xapo_release(void *self) { (void)self; return 1; }

static void init_xa2_vtables(void) {
    if (g_xa2_vtbl_init) return;
    /* Exact XAudio2 2.7 (DirectX SDK June 2010) IXAudio2 COM vtable used by Fallout 4 1.10.163 */
    for (int i = 0; i < 20; ++i) g_xa2_vtbl[i] = (void *)xa2_stub_ok;
    g_xa2_vtbl[0]  = (void *)xa2_qi;
    g_xa2_vtbl[1]  = (void *)xa2_addref;
    g_xa2_vtbl[2]  = (void *)xa2_release;
    g_xa2_vtbl[3]  = (void *)xa2_get_device_count;       /* IXAudio2::GetDeviceCount */
    g_xa2_vtbl[4]  = (void *)xa2_get_device_details;     /* IXAudio2::GetDeviceDetails */
    g_xa2_vtbl[5]  = (void *)xa2_initialize;             /* IXAudio2::Initialize */
    g_xa2_vtbl[8]  = (void *)xa2_create_source_voice;    /* IXAudio2::CreateSourceVoice */
    g_xa2_vtbl[9]  = (void *)xa2_create_submix_voice;    /* IXAudio2::CreateSubmixVoice */
    g_xa2_vtbl[10] = (void *)xa2_create_mastering_voice; /* IXAudio2::CreateMasteringVoice */
    g_xa2_vtbl[11] = (void *)xa2_start_engine;           /* IXAudio2::StartEngine */
    g_xa2_vtbl[12] = (void *)xa2_stop_engine;            /* IXAudio2::StopEngine */

    for (int i = 0; i < 16; ++i) g_xapo_vtbl[i] = (void *)xa2_stub_ok;
    g_xapo_vtbl[0] = (void *)xa2_qi;
    g_xapo_vtbl[1] = (void *)xapo_addref;
    g_xapo_vtbl[2] = (void *)xapo_release;

    for (int i = 0; i < 24; ++i) g_mv_vtbl[i] = (void *)xa2_stub_ok;
    g_mv_vtbl[12] = (void *)mv_set_volume;
    g_mv_vtbl[13] = (void *)mv_get_volume;
    g_mv_vtbl[18] = (void *)mv_destroy;

    for (int i = 0; i < 32; ++i) g_sv_vtbl[i] = (void *)xa2_stub_ok;
    g_sv_vtbl[12] = (void *)sv_set_volume;       /* IXAudio2Voice::SetVolume */
    g_sv_vtbl[13] = (void *)sv_get_volume;       /* IXAudio2Voice::GetVolume */
    g_sv_vtbl[16] = (void *)sv_set_output_matrix;/* IXAudio2Voice::SetOutputMatrix */
    g_sv_vtbl[18] = (void *)sv_destroy;          /* IXAudio2Voice::DestroyVoice */
    g_sv_vtbl[19] = (void *)sv_start;            /* IXAudio2SourceVoice::Start */
    g_sv_vtbl[20] = (void *)sv_stop;             /* IXAudio2SourceVoice::Stop */
    g_sv_vtbl[21] = (void *)sv_submit_buffer;    /* IXAudio2SourceVoice::SubmitSourceBuffer */
    g_sv_vtbl[22] = (void *)sv_flush;            /* IXAudio2SourceVoice::FlushSourceBuffers */
    g_sv_vtbl[25] = (void *)sv_get_state;        /* IXAudio2SourceVoice::GetState */
    g_sv_vtbl[26] = (void *)sv_set_freq;         /* IXAudio2SourceVoice::SetFrequencyRatio */
    g_xa2_vtbl_init = 1;
}

int32_t f4_shim_XAudio2Create(void **pp_xaudio2, uint32_t flags, uint32_t processor) {
    (void)flags; (void)processor;
    init_xa2_vtables();
    if (!pp_xaudio2) return (int32_t)0x80070057u;
    F4XA2Engine *e = (F4XA2Engine *)f4_rust_calloc(1, sizeof(F4XA2Engine));
    if (!e) return (int32_t)0x8007000Eu;
    e->vtbl = g_xa2_vtbl;
    e->ref_count = 1;
    e->running = 1;
    *pp_xaudio2 = e;
    fprintf(stderr, "[MacFO4] XAudio2Create (2.7 COM -> CoreAudio 48kHz stereo)\n");
    return 0;
}

/* Fallout 4 1.10.163 statically-linked XAudio2Create (0x141af4e90) and XAudio2CreateReverb (0x141af4f30) */
int32_t f4fn_141af4e90(void **pp_xaudio2, uint32_t flags, uint32_t processor) {
    return f4_shim_XAudio2Create(pp_xaudio2, flags, processor);
}

int32_t f4fn_141af4f30(void **pp_reverb, uint32_t flags) {
    (void)flags;
    init_xa2_vtables();
    if (!pp_reverb) return (int32_t)0x80070057u;
    F4XA2Engine *fx = (F4XA2Engine *)f4_rust_calloc(1, sizeof(F4XA2Engine));
    if (!fx) return (int32_t)0x8007000Eu;
    fx->vtbl = g_xapo_vtbl;
    fx->ref_count = 1;
    *pp_reverb = fx;
    return 0;
}

int f4_xaudio2_init(void) {
    init_xa2_vtables();
    g_audio_ready = 1;
    return 0;
}

void f4_xaudio2_shutdown(void) {
    if (g_output_unit) {
        AudioOutputUnitStop(g_output_unit);
        AudioUnitUninitialize(g_output_unit);
        AudioComponentInstanceDispose(g_output_unit);
        g_output_unit = NULL;
        g_output_running = 0;
    }
    g_audio_ready = 0;
}

/* ---- X3DAudio Spatializer backed by Rust f4_audio_mix_3d_stereo ---- */
typedef struct F4X3DVec { float x, y, z; } F4X3DVec;
typedef struct F4X3DListener { F4X3DVec front, top, pos, vel; void *cone; } F4X3DListener;
typedef struct F4X3DEmitter { void *cone; F4X3DVec front, top, pos, vel; } F4X3DEmitter;
typedef struct F4X3DDsp {
    float *matrix;
    float *delays;
    uint32_t src_ch, dst_ch;
    float lpf_direct, lpf_reverb, reverb_level, doppler, angle, dist;
} F4X3DDsp;

int32_t f4_shim_X3DAudioInitialize(uint32_t speaker_mask, float speed_of_sound, uint8_t *instance) {
    (void)speaker_mask; (void)speed_of_sound;
    if (instance) memset(instance, 0, 20);
    return 0;
}

void f4_shim_X3DAudioCalculate(
    const uint8_t *instance,
    const void *listener_raw,
    const void *emitter_raw,
    uint32_t flags,
    void *dsp_raw
) {
    (void)instance; (void)flags;
    if (!listener_raw || !emitter_raw || !dsp_raw) return;
    const F4X3DListener *L = (const F4X3DListener *)listener_raw;
    const F4X3DEmitter *E = (const F4X3DEmitter *)emitter_raw;
    F4X3DDsp *D = (F4X3DDsp *)dsp_raw;

    float dx = E->pos.x - L->pos.x;
    float dy = E->pos.y - L->pos.y;
    float dz = E->pos.z - L->pos.z;
    D->dist = sqrtf(dx * dx + dy * dy + dz * dz);
    D->doppler = 1.0f;
    D->lpf_direct = 1.0f;
    D->lpf_reverb = 1.0f;
    D->reverb_level = 0.0f;

    if (D->matrix && D->src_ch >= 1 && D->dst_ch >= 2) {
        float mono = 1.0f;
        float lr[2] = { 0.0f, 0.0f };
        f4_audio_mix_3d_stereo(
            &mono, 1,
            L->pos.x, L->pos.y, L->pos.z,
            L->front.x, L->front.y, L->front.z,
            E->pos.x, E->pos.y, E->pos.z,
            g_master_volume, 4096.0f,
            lr
        );
        D->matrix[0] = lr[0];
        D->matrix[1] = lr[1];
    }
}

/* End-to-end COM XAudio2 + X3DAudio + real-time stereo mixer self-test */
int f4_xaudio2_render_mix_test(float *out_peak_l, float *out_peak_r, uint32_t *out_frames_mixed) {
    void *xa2 = NULL, *mv = NULL, *sv = NULL;
    if (f4_shim_XAudio2Create(&xa2, 0, 1) != 0 || !xa2) return -1;
    void **vt = *(void ***)xa2;
    uint32_t dev_count = 0;
    if (((int32_t (*)(void *, uint32_t *))vt[3])(xa2, &dev_count) != 0 || dev_count != 1) return -2;
    if (((int32_t (*)(void *, void **, uint32_t, uint32_t, uint32_t, uint32_t, const void *))vt[10])(
            xa2, &mv, 2, 48000, 0, 0, NULL) != 0) return -2;

    F4WaveFormatEx wf = { 1 /* PCM */, 1, 48000, 96000, 2, 16, 0 };
    if (((int32_t (*)(void *, void **, const F4WaveFormatEx *, uint32_t, float, void *, const void *, const void *))vt[8])(
            xa2, &sv, &wf, 0, 2.0f, NULL, NULL, NULL) != 0) return -3;

    /* Compute 3D stereo pan matrix (Fallout 4 Z-up: facing +Y, emitter to listener's right at +100 X) */
    uint8_t x3d[20];
    f4_shim_X3DAudioInitialize(3, 343.5f, x3d);
    F4X3DListener L = { {0, 1, 0}, {0, 0, 1}, {0, 0, 0}, {0, 0, 0}, NULL };
    F4X3DEmitter E = { NULL, {0, -1, 0}, {0, 0, 1}, {100.0f, 0, 0}, {0, 0, 0} };
    float mat[2] = {0, 0};
    F4X3DDsp dsp;
    memset(&dsp, 0, sizeof(dsp));
    dsp.matrix = mat; dsp.src_ch = 1; dsp.dst_ch = 2;
    f4_shim_X3DAudioCalculate(x3d, &L, &E, 1, &dsp);

    void **svt = *(void ***)sv;
    ((int32_t (*)(void *, void *, uint32_t, uint32_t, const float *, uint32_t))svt[16])(sv, mv, 1, 2, mat, 0);

    int16_t sine[256];
    for (int i = 0; i < 256; ++i) {
        sine[i] = (int16_t)(sinf((float)i * 0.25f) * 28000.0f);
    }
    F4XAudio2Buffer xbuf;
    memset(&xbuf, 0, sizeof(xbuf));
    xbuf.AudioBytes = sizeof(sine);
    xbuf.pAudioData = (const uint8_t *)sine;
    if (((int32_t (*)(void *, const F4XAudio2Buffer *, const void *))svt[21])(sv, &xbuf, NULL) != 0) return -4;
    ((int32_t (*)(void *, uint32_t, uint32_t))svt[19])(sv, 0, 0);

    float mix_out[512];
    uint32_t mixed = f4_xaudio2_mix_frames(mix_out, 256);
    float pk_l = 0.0f, pk_r = 0.0f;
    for (uint32_t i = 0; i < 256; ++i) {
        float al = fabsf(mix_out[i * 2 + 0]);
        float ar = fabsf(mix_out[i * 2 + 1]);
        if (al > pk_l) pk_l = al;
        if (ar > pk_r) pk_r = ar;
    }

    F4XAudio2VoiceState st;
    ((void (*)(void *, F4XAudio2VoiceState *, uint32_t))svt[25])(sv, &st, 0);
    ((void (*)(void *))svt[18])(sv);
    void **mvt = *(void ***)mv;
    ((void (*)(void *))mvt[18])(mv);
    ((uint32_t (*)(void *))vt[2])(xa2);

    if (out_peak_l) *out_peak_l = pk_l;
    if (out_peak_r) *out_peak_r = pk_r;
    if (out_frames_mixed) *out_frames_mixed = mixed;
    return (mixed == 256 && st.SamplesPlayed == 256 && st.BuffersQueued == 0 && pk_l + pk_r > 0.1f) ? 0 : -5;
}
