#include "f4_frame_pacing.h"

#include <mach/mach_time.h>
#include <sched.h>
#include <string.h>
#include <time.h>

static mach_timebase_info_data_t g_tb = {0, 0};
static F4FramePacer g_global_pacer;
static int g_global_pacer_init = 0;

uint64_t f4_monotonic_now_ns(void) {
    if (g_tb.denom == 0) {
        mach_timebase_info(&g_tb);
        if (g_tb.denom == 0) {
            g_tb.numer = 1;
            g_tb.denom = 1;
        }
    }
    uint64_t t = mach_absolute_time();
    if (g_tb.numer == g_tb.denom) return t;
    __uint128_t scaled = ((__uint128_t)t * (__uint128_t)g_tb.numer) / (__uint128_t)g_tb.denom;
    return (uint64_t)scaled;
}

float f4_pacing_havok_max_time(uint32_t target_fps) {
    if (target_fps == 0) target_fps = 60;
    if (target_fps < 30) target_fps = 30;
    if (target_fps > 240) target_fps = 240;
    return 1.0f / (float)target_fps;
}

F4PacingPlan f4_pacing_compute_plan(const F4PacingConfig *cfg) {
    F4PacingPlan plan;
    memset(&plan, 0, sizeof(plan));

    F4PacingConfig c;
    if (cfg) {
        c = *cfg;
    } else {
        memset(&c, 0, sizeof(c));
        c.mode = F4_PACING_HAVOK_60;
        c.requested_fps = 60;
        c.display_hz = 60;
        c.vsync_enabled = 1;
    }

    uint32_t disp_hz = c.display_hz > 0 ? c.display_hz : 60;
    uint32_t eff_fps = 60;

    switch (c.mode) {
        case F4_PACING_HAVOK_60:
            eff_fps = (c.requested_fps > 0 && c.requested_fps <= 60) ? c.requested_fps : 60;
            break;
        case F4_PACING_PROMOTION_120:
            eff_fps = c.requested_fps > 0 ? c.requested_fps : (disp_hz >= 120 ? 120 : disp_hz);
            if (eff_fps > 240) eff_fps = 240;
            break;
        case F4_PACING_ADAPTIVE:
            eff_fps = c.requested_fps > 0 ? c.requested_fps : disp_hz;
            if (eff_fps > disp_hz) eff_fps = disp_hz;
            break;
        case F4_PACING_UNLIMITED:
            eff_fps = 0;
            break;
    }

    plan.target_fps = eff_fps;
    plan.target_frame_ns = eff_fps > 0 ? (1000000000ULL / (uint64_t)eff_fps) : 0ULL;

    /* Single-owner rule: never stack CPU sleep on top of Metal VSync when target == display_hz */
    if (eff_fps == 0) {
        plan.owner = c.vsync_enabled ? F4_PACE_OWNER_METAL_VSYNC : F4_PACE_OWNER_NONE;
        plan.metal_display_sync = c.vsync_enabled ? 1 : 0;
    } else if (c.vsync_enabled && eff_fps == disp_hz) {
        plan.owner = F4_PACE_OWNER_METAL_VSYNC;
        plan.metal_display_sync = 1;
    } else {
        plan.owner = F4_PACE_OWNER_CPU_HYBRID;
        plan.metal_display_sync = (c.vsync_enabled && eff_fps > disp_hz) ? 1 : 0;
    }

    uint32_t havok_fps = eff_fps > 0 ? eff_fps : (disp_hz >= 120 ? 120 : 60);
    plan.havok_max_time = f4_pacing_havok_max_time(havok_fps);
    /* Complex scenes double the substep budget, capped at 1/30s (33.3 ms) */
    float complex_dt = plan.havok_max_time * 2.0f;
    if (complex_dt > (1.0f / 30.0f)) complex_dt = 1.0f / 30.0f;
    plan.havok_max_time_complex = complex_dt;
    plan.min_dt_sec = 1.0f / 240.0f; /* 4.167 ms floor prevents Havok zero-division */
    plan.max_dt_sec = 1.0f / 20.0f;  /* 50 ms ceiling prevents physics tunneling */
    return plan;
}

float f4_pacing_clamp_havok_dt(float raw_dt_sec, const F4PacingPlan *plan) {
    float min_dt = (plan && plan->min_dt_sec > 0.0f) ? plan->min_dt_sec : (1.0f / 240.0f);
    float max_dt = (plan && plan->max_dt_sec > 0.0f) ? plan->max_dt_sec : (1.0f / 20.0f);
    if (raw_dt_sec < min_dt) return min_dt;
    if (raw_dt_sec > max_dt) return max_dt;
    return raw_dt_sec;
}

void f4_pacer_init(F4FramePacer *pacer, const F4PacingConfig *cfg) {
    if (!pacer) return;
    memset(pacer, 0, sizeof(*pacer));
    pacer->plan = f4_pacing_compute_plan(cfg);
    uint64_t now = f4_monotonic_now_ns();
    pacer->frame_start_ns = now;
    pacer->last_present_ns = now;
    pacer->smoothed_fps = pacer->plan.target_fps > 0 ? (double)pacer->plan.target_fps : 60.0;
    pacer->smoothed_frame_ms = 1000.0 / pacer->smoothed_fps;
}

void f4_pacer_reconfigure(F4FramePacer *pacer, const F4PacingConfig *cfg) {
    if (!pacer) return;
    pacer->plan = f4_pacing_compute_plan(cfg);
}

void f4_pacer_begin_frame(F4FramePacer *pacer) {
    if (!pacer) return;
    pacer->frame_start_ns = f4_monotonic_now_ns();
}

float f4_pacer_wait_present(F4FramePacer *pacer) {
    if (!pacer) return 1.0f / 60.0f;
    uint64_t now = f4_monotonic_now_ns();

    if (pacer->plan.owner == F4_PACE_OWNER_CPU_HYBRID && pacer->plan.target_frame_ns > 0) {
        uint64_t deadline = pacer->last_present_ns + pacer->plan.target_frame_ns;
        if (now < deadline) {
            uint64_t rem = deadline - now;
            /* Coarse sleep leaving 1.5 ms spin margin for sub-millisecond accuracy on Apple Silicon */
            const uint64_t spin_margin_ns = 1500000ULL;
            if (rem > spin_margin_ns) {
                uint64_t sleep_ns = rem - spin_margin_ns;
                struct timespec ts;
                ts.tv_sec = (time_t)(sleep_ns / 1000000000ULL);
                ts.tv_nsec = (long)(sleep_ns % 1000000000ULL);
                nanosleep(&ts, NULL);
            }
            while ((now = f4_monotonic_now_ns()) < deadline) {
                sched_yield();
            }
        }
    }

    uint64_t dt_ns = (now > pacer->last_present_ns) ? (now - pacer->last_present_ns) : 0ULL;
    pacer->last_present_ns = now;
    pacer->frame_index++;

    float raw_dt = (float)((double)dt_ns * 1e-9);
    float clamped_dt = f4_pacing_clamp_havok_dt(raw_dt, &pacer->plan);
    pacer->last_raw_dt_sec = raw_dt;
    pacer->last_clamped_dt_sec = clamped_dt;

    if (dt_ns > 0) {
        double ms = (double)dt_ns * 1e-6;
        pacer->smoothed_frame_ms = pacer->smoothed_frame_ms * 0.9 + ms * 0.1;
        if (pacer->smoothed_frame_ms > 0.001) {
            pacer->smoothed_fps = 1000.0 / pacer->smoothed_frame_ms;
        }
    }
    return clamped_dt;
}

F4FramePacer *f4_pacer_global(void) {
    if (!g_global_pacer_init) {
        F4PacingConfig def = { F4_PACING_HAVOK_60, 60, 60, 1, 1 };
        f4_pacer_init(&g_global_pacer, &def);
        g_global_pacer_init = 1;
    }
    return &g_global_pacer;
}
