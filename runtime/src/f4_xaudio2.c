/* Native CoreAudio / XAudio2 + X3DAudio shim backed by Rust spatial audio mixer (`f4_audio_mix_3d_stereo`). */
#include "f4_runtime.h"

#include <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int g_audio_ready = 0;
static float g_master_volume = 1.0f;

int f4_xaudio2_init(void) {
    g_audio_ready = 1;
    return 0;
}

void f4_xaudio2_shutdown(void) {
    g_audio_ready = 0;
}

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
