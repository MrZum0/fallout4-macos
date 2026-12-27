#ifndef F4_RUST_CORE_H
#define F4_RUST_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Allocator telemetry & sharded fast allocator ---- */
typedef struct F4AllocStats {
    uint64_t total_allocs;
    uint64_t total_frees;
    uint64_t live_bytes;
    uint64_t peak_bytes;
    uint64_t slab_hits;
} F4AllocStats;

void *f4_rust_alloc(size_t size);
void *f4_rust_aligned_alloc(size_t size, size_t alignment);
void *f4_rust_calloc(size_t count, size_t size);
void *f4_rust_realloc(void *ptr, size_t new_size);
void f4_rust_free(void *ptr);
void f4_rust_alloc_stats(F4AllocStats *out_stats);

/* ---- Zero-copy BA2 archive engine (v1 + Next-Gen v7/v8) ---- */
typedef struct F4Ba2Handle F4Ba2Handle;

typedef struct F4Ba2Info {
    uint32_t version;      /* 1 (1.10.163), 7 or 8 (Next-Gen) */
    uint32_t is_dx10;      /* 0 = GNRL, 1 = DX10 */
    uint32_t file_count;
    uint64_t name_table_offset;
} F4Ba2Info;

F4Ba2Handle *f4_ba2_open(const char *path);
void f4_ba2_close(F4Ba2Handle *handle);
int f4_ba2_get_info(const F4Ba2Handle *handle, F4Ba2Info *out_info);
int f4_ba2_contains(const F4Ba2Handle *handle, const char *rel_path);
int f4_ba2_extract_file(
    const F4Ba2Handle *handle,
    const char *rel_path,
    uint8_t **out_buf,
    size_t *out_len
);
void f4_rust_free_buffer(uint8_t *buf, size_t len);
int f4_ba2_transcode_v7_to_v1(const char *src_path, const char *dst_path);

/* ---- Case-insensitive VFS + Mod/DLC overlay ---- */
typedef struct F4VfsHandle F4VfsHandle;

F4VfsHandle *f4_vfs_create(const char *game_root);
void f4_vfs_destroy(F4VfsHandle *vfs);
int f4_vfs_mount_ba2(F4VfsHandle *vfs, const char *ba2_path);
int f4_vfs_mount_directory(F4VfsHandle *vfs, const char *dir_path, int priority);
int f4_vfs_resolve_path(
    const F4VfsHandle *vfs,
    const char *win_path,
    char *out_buf,
    size_t out_cap
);
int f4_vfs_read_file(
    const F4VfsHandle *vfs,
    const char *win_path,
    uint8_t **out_buf,
    size_t *out_len
);
uint64_t f4_vfs_cache_hits(const F4VfsHandle *vfs);
uint64_t f4_vfs_cache_misses(const F4VfsHandle *vfs);

/* ---- ESM / ESP / ESL & All-6-DLC plugin resolver ---- */
typedef struct F4DlcStatus {
    char filename[64];
    char display_name[64];
    uint32_t steam_appid;
    uint32_t present;
    uint32_t enabled;
    uint32_t is_esl;
    uint32_t record_count;
} F4DlcStatus;

int f4_plugins_scan_dlcs(const char *data_dir, F4DlcStatus *out_list, size_t max_items);
int f4_plugins_write_load_order(
    const char *data_dir,
    const char *plugins_txt_path,
    const char *dlclist_txt_path
);
/* Pass enabled_csv="" for Base Game Only (0 DLCs), or comma-separated filenames for a custom subset.
 * Automatically skips any mod whose required TES4 MAST master is absent or disabled. */
int f4_plugins_write_filtered_load_order(
    const char *data_dir,
    const char *plugins_txt_path,
    const char *dlclist_txt_path,
    const char *enabled_csv
);
int f4_plugins_inspect_header(
    const char *plugin_path,
    float *out_version,
    uint32_t *out_records,
    uint32_t *out_flags,
    uint32_t *out_master_count
);

/* ---- DXBC SM4/SM5 -> Metal Shading Language (MSL 3.0) compiler + disk cache ---- */
typedef struct F4DxbcShaderInfo {
    uint32_t stage;       /* 0 = pixel, 1 = vertex, 2 = geometry, 3 = hull, 4 = domain, 5 = compute */
    uint32_t major_ver;
    uint32_t minor_ver;
    uint32_t instruction_count;
    uint32_t input_count;
    uint32_t output_count;
    uint32_t cbuffer_count;
    uint64_t hash;
} F4DxbcShaderInfo;

int f4_dxbc_inspect_rust(const uint8_t *bytecode, size_t len, F4DxbcShaderInfo *out_info);
int f4_dxbc_translate_to_msl_rust(
    const uint8_t *bytecode,
    size_t len,
    const char *cache_dir,
    char **out_msl,
    size_t *out_msl_len,
    F4DxbcShaderInfo *out_info
);
void f4_rust_free_string(char *s);

/* ---- DDS / DX10 texture -> Apple Silicon MTLPixelFormat mapper ---- */
typedef struct F4DdsInfo {
    uint32_t width;
    uint32_t height;
    uint32_t mip_count;
    uint32_t array_size;
    uint32_t dxgi_format;
    uint32_t mtl_pixel_format;
    uint32_t block_bytes;
    uint32_t data_offset;
} F4DdsInfo;

int f4_dds_parse_header(const uint8_t *data, size_t len, F4DdsInfo *out_info);
uint32_t f4_dxgi_to_mtl_pixel_format(uint32_t dxgi_format);

/* ---- Spatial audio mixer & Bethesda FUZ / WAV parser ---- */
typedef struct F4AudioClipInfo {
    uint32_t sample_rate;
    uint32_t channels;
    uint32_t bits_per_sample;
    uint32_t data_offset;
    uint32_t data_size;
    uint32_t lip_size;
    uint32_t is_xwm;
} F4AudioClipInfo;

int f4_audio_inspect_buffer(const uint8_t *data, size_t len, F4AudioClipInfo *out_info);
void f4_audio_mix_3d_stereo(
    const float *mono_in,
    size_t frames,
    float listener_x, float listener_y, float listener_z,
    float forward_x, float forward_y, float forward_z,
    float source_x, float source_y, float source_z,
    float gain,
    float max_distance,
    float *stereo_accum_out
);

/* ---- Fallout 4 .fos Savegame inspector (for Steam Auto-Cloud & launcher) ---- */
typedef struct F4SaveHeader {
    uint32_t save_number;
    uint32_t player_level;
    uint32_t plugin_count;
    char player_name[64];
    char location[128];
    char playtime[32];
} F4SaveHeader;

int f4_save_parse_header(const char *fos_path, F4SaveHeader *out_header);

/* ---- Core library version & health check ---- */
const char *f4_rust_core_version(void);

#ifdef __cplusplus
}
#endif

#endif /* F4_RUST_CORE_H */
