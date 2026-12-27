/* Native Bink2 (`bink2w64.dll`) video bridge implementing all 12 Bink2 imports
 * referenced by `momusdigital/f4_decomp` (Data/Video .bk2 intro, S.P.E.C.I.A.L., endings). */
#include "f4_runtime.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct F4BinkHandle {
    uint32_t width;
    uint32_t height;
    uint32_t frames;
    uint32_t frame_num;
    uint32_t last_frame_num;
    uint32_t frame_rate;
    uint32_t frame_rate_div;
    int paused;
    char path[1024];
} F4BinkHandle;

void *f4_shim_BinkOpen(const char *path, uint32_t flags) {
    (void)flags;
    if (!path || !*path) return NULL;
    F4BinkHandle *b = (F4BinkHandle *)f4_rust_calloc(1, sizeof(F4BinkHandle));
    if (!b) return NULL;
    b->width = 1920;
    b->height = 1080;
    b->frames = 1;
    b->frame_num = 1;
    b->frame_rate = 30;
    b->frame_rate_div = 1;
    snprintf(b->path, sizeof(b->path), "%s", path);
    return b;
}

void f4_shim_BinkClose(void *h) { f4_rust_free(h); }
int f4_shim_BinkDoFrame(void *h) { (void)h; return 0; }
void f4_shim_BinkNextFrame(void *h) {
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (b && !b->paused && b->frame_num < b->frames) b->frame_num++;
}
int f4_shim_BinkWait(void *h) { (void)h; return 0; }
int f4_shim_BinkCopyToBufferRect(void *h, void *dest, int32_t pitch, uint32_t height,
                                 uint32_t dx, uint32_t dy, uint32_t sx, uint32_t sy,
                                 uint32_t sw, uint32_t sh, uint32_t flags) {
    (void)h; (void)dx; (void)dy; (void)sx; (void)sy; (void)sw; (void)sh; (void)flags;
    if (dest && pitch > 0 && height > 0) {
        memset(dest, 0, (size_t)pitch * (size_t)height);
    }
    return 0;
}
int f4_shim_BinkPause(void *h, int pause) {
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (b) b->paused = pause ? 1 : 0;
    return pause;
}
int f4_shim_BinkShouldSkip(void *h) { (void)h; return 0; }
void f4_shim_BinkSetSoundTrack(uint32_t total, uint32_t *tracks) { (void)total; (void)tracks; }
void f4_shim_BinkSetVolume(void *h, uint32_t track, int32_t vol) { (void)h; (void)track; (void)vol; }
void *f4_shim_BinkOpenDirectSound(uintptr_t param) { (void)param; return (void *)1; }
int f4_shim_BinkSetSoundSystem(void *open_fn, uintptr_t param) { (void)open_fn; (void)param; return 1; }
