#ifndef F4_RUNTIME_H
#define F4_RUNTIME_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "f4_rust_core.h"
#include "f4_frame_pacing.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum F4RenderBackend {
    F4_BACKEND_AUTO = 0,
    F4_BACKEND_METAL_NATIVE = 1,
    F4_BACKEND_DXMT = 2
} F4RenderBackend;

typedef struct F4RuntimeConfig {
    char game_root[1024];
    char user_docs[1024];
    char shader_cache_dir[1024];
    uint32_t width;
    uint32_t height;
    uint32_t fps_cap;
    int borderless;
    int vsync;
    int metalfx_upscale;
    int steam_enabled;
    F4RenderBackend backend;
} F4RuntimeConfig;

typedef struct F4PeImageInfo {
    uint64_t pe_image_base;
    uint64_t host_image_base;
    uint32_t size_of_image;
    uint32_t entry_rva;
    uint32_t text_rva;
    uint32_t text_size;
    uint32_t probes_matched;
    uint32_t relocs_applied;
    uint32_t native_vtables_patched;
    uint32_t imports_resolved;
    uint32_t data_symbols_bound;
    int valid_1_10_163;
} F4PeImageInfo;

typedef struct F4IatShimEntry {
    const char *name;
    void *fn;
} F4IatShimEntry;

/* Runtime lifecycle & config */
void f4_runtime_set_config(const F4RuntimeConfig *cfg);
const F4RuntimeConfig *f4_runtime_get_config(void);
int f4_runtime_init(const F4RuntimeConfig *cfg);
void f4_runtime_shutdown(void);
F4VfsHandle *f4_runtime_get_vfs(void);

/* PE loader & function table */
int f4_pe_load_memory(const uint8_t *pe_bytes, size_t len, F4PeImageInfo *out_info);
int f4_pe_load_image(const char *exe_path, F4PeImageInfo *out_info);
void f4_pe_unload(void);
void *f4_pe_va_to_host(uint64_t pe_va);
int f4_pe_is_host_pe_address(const void *ptr);
uint64_t f4_pe_host_to_va(const void *ptr);
void *f4_lookup_native_fn(uint64_t pe_va);
size_t f4_native_fn_table_count(void);
size_t f4_pe_data_binding_count(void);
uint32_t f4_pe_bind_data_symbols(void);

/* Cross-ABI C++ EH / SEH unwind runtime & crash diagnostics */
void f4_eh_install_crash_handler(void);
int f4_eh_try_invoke(void (*fn)(void *), void *ctx, uint32_t *out_exception_code);
uint32_t f4_eh_last_exception_code(void);
void *f4_eh_last_exception_object(void);
uint64_t f4_eh_last_fault_va(void);
uint64_t f4_eh_last_fault_pc(void);
const char *f4_eh_last_fault_symbol(void);

/* IAT shim lookup */
const F4IatShimEntry *f4_get_iat_shims(size_t *out_count);
void *f4_lookup_iat_shim_by_name(const char *name);

/* TEB / TLS intrinsics runtime support */
void *f4_get_teb(void);
uint64_t f4_read_gs_qword(uint32_t offset);

/* D3D11 / Metal / DXMT bridge */
void f4_d3d11_bind_window_layer(void *ca_metal_layer, uint32_t width, uint32_t height);
void *f4_d3d11_get_window_layer(void);
int f4_d3d11_init_backend(F4RenderBackend requested);
F4RenderBackend f4_d3d11_active_backend(void);
const char *f4_d3d11_backend_name(F4RenderBackend backend);
int f4_d3d11_metalfx_available(void);
uint64_t f4_d3d11_frames_presented(void);
int f4_d3d11_render_boot_frame(float r, float g, float b);
int f4_metal_compile_dxbc_smoke(const uint8_t *dxbc, size_t len, char *err_buf, size_t err_cap);
int f4_metal_render_pipeline_smoke(
    const uint8_t *vs_dxbc, size_t vs_len,
    const uint8_t *ps_dxbc, size_t ps_len,
    const uint8_t *cs_dxbc, size_t cs_len,
    uint8_t out_rgba[4],
    float out_compute[4]
);
int f4_metal_mrt_and_metalfx_smoke(
    const uint8_t *vs_dxbc, size_t vs_len,
    const uint8_t *mrt_ps_dxbc, size_t mrt_ps_len,
    uint8_t out_albedo[4],
    uint8_t out_normal[4],
    uint8_t out_upscaled[4],
    int *out_metalfx_used
);

/* Native subsystems */
int f4_steam_init_runtime(const char *data_dir);
void f4_steam_shutdown_runtime(void);
int f4_steam_is_online(void);
int f4_steam_is_dlc_installed(uint32_t app_id);
void f4_steam_set_base_only(int enabled);
int f4_steam_is_base_only(void);
void f4_input_init(void);
void f4_input_shutdown(void);
void f4_input_post_key(uint32_t vk, int down);
void f4_input_post_mouse_delta(float dx, float dy);
int f4_xaudio2_init(void);
void f4_xaudio2_shutdown(void);
int32_t f4_shim_XAudio2Create(void **pp_xaudio2, uint32_t flags, uint32_t processor);
uint32_t f4_xaudio2_mix_frames(float *out_interleaved_lr, uint32_t frame_count);
int f4_xaudio2_render_mix_test(float *out_peak_l, float *out_peak_r, uint32_t *out_frames_mixed);
int f4_bink_get_info(void *h, uint32_t *w, uint32_t *h_out, uint32_t *frames,
                     uint32_t *fps_num, uint32_t *fps_den, int *hw_decoded);

#ifdef __cplusplus
}
#endif

#endif /* F4_RUNTIME_H */
