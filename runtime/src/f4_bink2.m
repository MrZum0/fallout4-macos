/* Native Bink2 (`bink2w64.dll`) video bridge with real Bink1/Bink2 header parsing,
 * hardware-accelerated Apple Silicon AVFoundation (`AVAssetReader` BGRA32) playback,
 * and optional cached `ffmpeg` `.bk2` -> `.mp4` transcoding (inspired by MacBeth's FNVNativeVideo.m).
 *
 * Implements all 12 Bink2 imports referenced by `momusdigital/f4_decomp`. */
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#include "f4_runtime.h"
#include "f4_frame_pacing.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

/* Matches BINK struct prefix accessed directly by Creation Engine callers */
typedef struct F4BinkHandle {
    uint32_t width;
    uint32_t height;
    uint32_t frames;
    uint32_t frame_num;
    uint32_t last_frame_num;
    uint32_t frame_rate;
    uint32_t frame_rate_div;
    int paused;
    int hw_decoded;
    int32_t volume;
    uint64_t last_frame_ns;
    uint64_t frame_interval_ns;
    char path[1024];

    /* Retained Objective-C AVFoundation objects */
    void *av_asset;       /* AVURLAsset */
    void *av_reader;      /* AVAssetReader */
    void *av_output;      /* AVAssetReaderTrackOutput */
    uint8_t *bgra_frame;  /* Current decoded BGRA32 frame buffer */
    uint32_t bgra_stride;
    uint32_t bgra_h;
} F4BinkHandle;

static uint32_t rd_le32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

/* Parse real Bink1 ("BIK*") or Bink2 ("KB2*") file header if present */
static int parse_bink_header(const char *path, F4BinkHandle *b) {
    FILE *fp = fopen(path, "rb");
    if (!fp) return 0;
    uint8_t hdr[44];
    size_t n = fread(hdr, 1, sizeof(hdr), fp);
    fclose(fp);
    if (n < 36) return 0;

    int is_bink1 = (hdr[0] == 'B' && hdr[1] == 'I' && hdr[2] == 'K');
    int is_bink2 = (hdr[0] == 'K' && hdr[1] == 'B' && hdr[2] == '2');
    if (!is_bink1 && !is_bink2) return 0;

    uint32_t frames = rd_le32(hdr + 8);
    uint32_t w = rd_le32(hdr + 20);
    uint32_t h = rd_le32(hdr + 24);
    uint32_t fps_num = rd_le32(hdr + 28);
    uint32_t fps_den = rd_le32(hdr + 32);

    if (w >= 16 && w <= 7680 && h >= 16 && h <= 4320) {
        b->width = w;
        b->height = h;
    }
    if (frames > 0 && frames < 10000000) b->frames = frames;
    if (fps_num > 0 && fps_den > 0) {
        b->frame_rate = fps_num;
        b->frame_rate_div = fps_den;
    }
    return 1;
}

static int file_exists_regular(const char *p) {
    struct stat st;
    return p && *p && stat(p, &st) == 0 && S_ISREG(st.st_mode);
}

static int ends_with_ci(const char *s, const char *suf) {
    size_t sl = strlen(s), sufl = strlen(suf);
    if (sl < sufl) return 0;
    for (size_t i = 0; i < sufl; ++i) {
        if (tolower((unsigned char)s[sl - sufl + i]) != tolower((unsigned char)suf[i])) return 0;
    }
    return 1;
}

/* Open a macOS hardware-accelerated AVAssetReader (BGRA32) for an .mp4/.mov/.m4v file */
static int open_avfoundation_reader(F4BinkHandle *b, const char *media_path) {
    @autoreleasepool {
        NSString *nsPath = [NSString stringWithUTF8String:media_path];
        if (!nsPath) return 0;
        NSURL *url = [NSURL fileURLWithPath:nsPath];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
        NSArray<AVAssetTrack *> *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
        if (tracks.count == 0) return 0;

        AVAssetTrack *track = tracks.firstObject;
        NSError *err = nil;
        AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&err];
        if (!reader || err) return 0;

        NSDictionary *settings = @{
            (NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)
        };
        AVAssetReaderTrackOutput *output = [[AVAssetReaderTrackOutput alloc] initWithTrack:track outputSettings:settings];
        output.alwaysCopiesSampleData = NO;
        if (![reader canAddOutput:output]) return 0;
        [reader addOutput:output];
        if (![reader startReading]) return 0;

        CGSize nat = track.naturalSize;
        if (nat.width >= 16 && nat.height >= 16) {
            b->width = (uint32_t)nat.width;
            b->height = (uint32_t)nat.height;
        }
        float fps = track.nominalFrameRate;
        if (fps >= 1.0f && fps <= 240.0f) {
            b->frame_rate = (uint32_t)(fps * 1000.0f + 0.5f);
            b->frame_rate_div = 1000;
        }
        double dur = CMTimeGetSeconds(asset.duration);
        if (dur > 0.0 && b->frame_rate > 0 && b->frame_rate_div > 0) {
            uint32_t est = (uint32_t)(dur * ((double)b->frame_rate / (double)b->frame_rate_div) + 0.5);
            if (est > 0) b->frames = est;
        }

        b->av_asset = (__bridge_retained void *)asset;
        b->av_reader = (__bridge_retained void *)reader;
        b->av_output = (__bridge_retained void *)output;
        b->hw_decoded = 1;
        return 1;
    }
}

/* Locate an .mp4/.mov sidecar or cached ffmpeg transcode for a .bk2 path */
static int find_or_prepare_native_media(const char *resolved_path, char *out_media, size_t cap) {
    if (ends_with_ci(resolved_path, ".mp4") || ends_with_ci(resolved_path, ".mov") || ends_with_ci(resolved_path, ".m4v")) {
        if (file_exists_regular(resolved_path)) {
            snprintf(out_media, cap, "%s", resolved_path);
            return 1;
        }
    }
    /* Check sibling <stem>.mp4 or <stem>.mov next to the .bk2 */
    const char *dot = strrchr(resolved_path, '.');
    if (dot && (size_t)(dot - resolved_path) < cap - 8) {
        size_t stem_len = (size_t)(dot - resolved_path);
        const char *exts[] = { ".mp4", ".mov", ".m4v" };
        for (int i = 0; i < 3; ++i) {
            snprintf(out_media, cap, "%.*s%s", (int)stem_len, resolved_path, exts[i]);
            if (file_exists_regular(out_media)) return 1;
        }
    }
    /* Check ~/Library/Caches/MacFO4/video/<basename>.mp4 */
    const char *home = getenv("HOME");
    const char *base = strrchr(resolved_path, '/');
    base = base ? base + 1 : resolved_path;
    if (home && *home) {
        char cache_dir[1024];
        snprintf(cache_dir, sizeof(cache_dir), "%s/Library/Caches/MacFO4/video", home);
        snprintf(out_media, cap, "%s/%s.mp4", cache_dir, base);
        if (file_exists_regular(out_media)) return 1;

        /* Optional on-demand ffmpeg transcode when a real .bk2 exists and ffmpeg is available */
        const char *auto_tc = getenv("MACFO4_BINK_AUTO_TRANSCODE");
        if (auto_tc && strcmp(auto_tc, "1") == 0 && file_exists_regular(resolved_path)) {
            @autoreleasepool {
                [[NSFileManager defaultManager] createDirectoryAtPath:[NSString stringWithUTF8String:cache_dir]
                                          withIntermediateDirectories:YES attributes:nil error:nil];
                NSString *ff = nil;
                for (NSString *cand in @[@"/opt/homebrew/bin/ffmpeg", @"/usr/local/bin/ffmpeg", @"/opt/local/bin/ffmpeg"]) {
                    if ([[NSFileManager defaultManager] isExecutableFileAtPath:cand]) { ff = cand; break; }
                }
                if (ff) {
                    NSTask *t = [[NSTask alloc] init];
                    t.executableURL = [NSURL fileURLWithPath:ff];
                    t.arguments = @[
                        @"-y", @"-loglevel", @"error",
                        @"-i", [NSString stringWithUTF8String:resolved_path],
                        @"-c:v", @"h264_videotoolbox", @"-pix_fmt", @"yuv420p",
                        @"-c:a", @"aac",
                        [NSString stringWithUTF8String:out_media]
                    ];
                    if ([t launchAndReturnError:nil]) {
                        [t waitUntilExit];
                        if (t.terminationStatus == 0 && file_exists_regular(out_media)) return 1;
                    }
                }
            }
        }
    }
    return 0;
}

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
    b->volume = 32768;

    /* Resolve via VFS if available, else normalize slashes */
    char resolved[1024];
    resolved[0] = '\0';
    F4VfsHandle *vfs = f4_runtime_get_vfs();
    if (vfs && f4_vfs_resolve_path(vfs, path, resolved, sizeof(resolved)) == 0 && resolved[0]) {
        snprintf(b->path, sizeof(b->path), "%s", resolved);
    } else {
        size_t i = 0;
        for (; path[i] && i + 1 < sizeof(b->path); ++i) {
            b->path[i] = (path[i] == '\\') ? '/' : path[i];
        }
        b->path[i] = '\0';
    }

    parse_bink_header(b->path, b);

    char native_media[1024];
    if (find_or_prepare_native_media(b->path, native_media, sizeof(native_media))) {
        open_avfoundation_reader(b, native_media);
    }

    if (b->frame_rate > 0 && b->frame_rate_div > 0) {
        double fps = (double)b->frame_rate / (double)b->frame_rate_div;
        if (fps > 0.1) b->frame_interval_ns = (uint64_t)(1e9 / fps);
    }
    if (b->frame_interval_ns == 0) b->frame_interval_ns = 33333333ULL;
    b->last_frame_ns = f4_monotonic_now_ns();
    return b;
}

void f4_shim_BinkClose(void *h) {
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (!b) return;
    @autoreleasepool {
        if (b->av_reader) {
            AVAssetReader *r = (__bridge_transfer AVAssetReader *)b->av_reader;
            [r cancelReading];
            b->av_reader = NULL;
        }
        if (b->av_output) {
            CFBridgingRelease(b->av_output);
            b->av_output = NULL;
        }
        if (b->av_asset) {
            CFBridgingRelease(b->av_asset);
            b->av_asset = NULL;
        }
    }
    if (b->bgra_frame) {
        f4_rust_free(b->bgra_frame);
        b->bgra_frame = NULL;
    }
    f4_rust_free(b);
}

int f4_shim_BinkDoFrame(void *h) {
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (!b) return 0;
    if (b->av_output && b->av_reader) {
        @autoreleasepool {
            AVAssetReader *reader = (__bridge AVAssetReader *)b->av_reader;
            AVAssetReaderTrackOutput *output = (__bridge AVAssetReaderTrackOutput *)b->av_output;
            if (reader.status == AVAssetReaderStatusReading) {
                CMSampleBufferRef sb = [output copyNextSampleBuffer];
                if (sb) {
                    CVImageBufferRef img = CMSampleBufferGetImageBuffer(sb);
                    if (img) {
                        CVPixelBufferLockBaseAddress(img, kCVPixelBufferLock_ReadOnly);
                        size_t w = CVPixelBufferGetWidth(img);
                        size_t hh = CVPixelBufferGetHeight(img);
                        size_t bpr = CVPixelBufferGetBytesPerRow(img);
                        const uint8_t *src = (const uint8_t *)CVPixelBufferGetBaseAddress(img);
                        if (src && w > 0 && hh > 0) {
                            uint32_t stride = (uint32_t)(w * 4);
                            size_t need = (size_t)stride * hh;
                            if (!b->bgra_frame || b->bgra_stride != stride || b->bgra_h != (uint32_t)hh) {
                                if (b->bgra_frame) f4_rust_free(b->bgra_frame);
                                b->bgra_frame = (uint8_t *)f4_rust_alloc(need);
                                b->bgra_stride = stride;
                                b->bgra_h = (uint32_t)hh;
                            }
                            if (b->bgra_frame) {
                                for (size_t y = 0; y < hh; ++y) {
                                    memcpy(b->bgra_frame + y * stride, src + y * bpr, stride);
                                }
                            }
                            b->width = (uint32_t)w;
                            b->height = (uint32_t)hh;
                        }
                        CVPixelBufferUnlockBaseAddress(img, kCVPixelBufferLock_ReadOnly);
                    }
                    CFRelease(sb);
                }
            }
        }
    }
    b->last_frame_num = b->frame_num;
    b->last_frame_ns = f4_monotonic_now_ns();
    return 0;
}

void f4_shim_BinkNextFrame(void *h) {
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (b && !b->paused && b->frame_num < b->frames) b->frame_num++;
}

int f4_shim_BinkWait(void *h) {
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (!b || b->paused) return 1;
    uint64_t now = f4_monotonic_now_ns();
    if (now < b->last_frame_ns + b->frame_interval_ns) return 1;
    return 0;
}

int f4_shim_BinkCopyToBufferRect(void *h, void *dest, int32_t pitch, uint32_t height,
                                 uint32_t dx, uint32_t dy, uint32_t sx, uint32_t sy,
                                 uint32_t sw, uint32_t sh, uint32_t flags) {
    (void)flags;
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (!dest || pitch <= 0 || height == 0) return 0;

    if (b && b->bgra_frame && b->bgra_stride > 0 && b->bgra_h > 0) {
        uint32_t copy_w = sw > 0 ? sw : b->width;
        uint32_t copy_h = sh > 0 ? sh : b->height;
        if (sx + copy_w > b->width) copy_w = (sx < b->width) ? (b->width - sx) : 0;
        if (sy + copy_h > b->height) copy_h = (sy < b->height) ? (b->height - sy) : 0;
        if (dy + copy_h > height) copy_h = (dy < height) ? (height - dy) : 0;
        uint32_t max_dst_w = (uint32_t)(pitch / 4);
        if (dx + copy_w > max_dst_w) copy_w = (dx < max_dst_w) ? (max_dst_w - dx) : 0;

        uint8_t *dst_base = (uint8_t *)dest;
        for (uint32_t y = 0; y < copy_h; ++y) {
            const uint8_t *src_row = b->bgra_frame + (size_t)(sy + y) * b->bgra_stride + (size_t)sx * 4;
            uint8_t *dst_row = dst_base + (size_t)(dy + y) * (size_t)pitch + (size_t)dx * 4;
            memcpy(dst_row, src_row, (size_t)copy_w * 4);
        }
        return 0;
    }

    memset(dest, 0, (size_t)pitch * (size_t)height);
    return 0;
}

int f4_shim_BinkPause(void *h, int pause) {
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (b) b->paused = pause ? 1 : 0;
    return pause;
}

int f4_shim_BinkShouldSkip(void *h) { (void)h; return 0; }
void f4_shim_BinkSetSoundTrack(uint32_t total, uint32_t *tracks) { (void)total; (void)tracks; }
void f4_shim_BinkSetVolume(void *h, uint32_t track, int32_t vol) {
    (void)track;
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (b) b->volume = vol;
}
void *f4_shim_BinkOpenDirectSound(uintptr_t param) { (void)param; return (void *)1; }
int f4_shim_BinkSetSoundSystem(void *open_fn, uintptr_t param) { (void)open_fn; (void)param; return 1; }

int f4_bink_get_info(void *h, uint32_t *w, uint32_t *h_out, uint32_t *frames,
                     uint32_t *fps_num, uint32_t *fps_den, int *hw_decoded) {
    F4BinkHandle *b = (F4BinkHandle *)h;
    if (!b) return -1;
    if (w) *w = b->width;
    if (h_out) *h_out = b->height;
    if (frames) *frames = b->frames;
    if (fps_num) *fps_num = b->frame_rate;
    if (fps_den) *fps_den = b->frame_rate_div;
    if (hw_decoded) *hw_decoded = b->hw_decoded;
    return 0;
}
