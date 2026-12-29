#ifndef F4_FRAME_PACING_H
#define F4_FRAME_PACING_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Single-owner frame pacing & Havok High-FPS physics stabilizer for Fallout 4 on Apple Silicon.
 * Inspired by pedroh77/MacBeth's FNVFramePacing architecture, extended for Fallout 4's
 * Creation Engine Havok `fMaxTime` scaling on 60 Hz & 120 Hz ProMotion displays. */

typedef enum F4PacingMode {
    F4_PACING_HAVOK_60 = 0,      /* Strict 60 FPS Havok-safe cap (fMaxTime = 1/60) */
    F4_PACING_PROMOTION_120 = 1, /* 120 Hz ProMotion with dynamic Havok fMaxTime scaling */
    F4_PACING_ADAPTIVE = 2,      /* Matches active display refresh rate with Havok fix */
    F4_PACING_UNLIMITED = 3      /* Uncapped (benchmark / debug) with safe delta ceiling */
} F4PacingMode;

typedef enum F4PacingOwner {
    F4_PACE_OWNER_NONE = 0,
    F4_PACE_OWNER_METAL_VSYNC = 1,
    F4_PACE_OWNER_CPU_HYBRID = 2
} F4PacingOwner;

typedef struct F4PacingConfig {
    F4PacingMode mode;
    uint32_t requested_fps;     /* 0 = use mode default */
    uint32_t display_hz;        /* Detected NSScreen maximumFramesPerSecond (e.g. 60 or 120) */
    int vsync_enabled;
    int low_latency_present;
} F4PacingConfig;

typedef struct F4PacingPlan {
    F4PacingOwner owner;
    uint32_t target_fps;         /* 0 = uncapped */
    uint64_t target_frame_ns;    /* 0 = uncapped */
    int metal_display_sync;      /* CAMetalLayer.displaySyncEnabled */
    float havok_max_time;        /* Creation Engine [HAVOK] fMaxTime */
    float havok_max_time_complex;/* Creation Engine [HAVOK] fMaxTimeComplex */
    float min_dt_sec;            /* Lower delta clamp (prevents zero-div in Papyrus/Havok) */
    float max_dt_sec;            /* Upper delta clamp (prevents tunneling on hitch) */
} F4PacingPlan;

typedef struct F4FramePacer {
    F4PacingPlan plan;
    uint64_t frame_index;
    uint64_t frame_start_ns;
    uint64_t last_present_ns;
    double smoothed_frame_ms;
    double smoothed_fps;
    float last_raw_dt_sec;
    float last_clamped_dt_sec;
} F4FramePacer;

/* Pure deterministic single-owner pacing planner */
F4PacingPlan f4_pacing_compute_plan(const F4PacingConfig *cfg);

/* Compute Creation Engine [HAVOK] fMaxTime for an effective FPS target */
float f4_pacing_havok_max_time(uint32_t target_fps);

/* Clamp raw frame delta time to keep Havok physics, dialogue & lockpicking stable */
float f4_pacing_clamp_havok_dt(float raw_dt_sec, const F4PacingPlan *plan);

/* Stateful frame pacer lifecycle */
void f4_pacer_init(F4FramePacer *pacer, const F4PacingConfig *cfg);
void f4_pacer_reconfigure(F4FramePacer *pacer, const F4PacingConfig *cfg);
void f4_pacer_begin_frame(F4FramePacer *pacer);
float f4_pacer_wait_present(F4FramePacer *pacer);

/* Global runtime pacer accessor (driven by swapchain_present & engine tick) */
F4FramePacer *f4_pacer_global(void);
uint64_t f4_monotonic_now_ns(void);

#ifdef __cplusplus
}
#endif

#endif /* F4_FRAME_PACING_H */
