/* Native Apple Silicon safe shims for NVIDIA GameWorks (`GFSDK_GodraysLib`, `GFSDK_SSAO_D3D11`, `NVAPI`)
 * so Fallout 4's volumetric lighting and HBAO+ code paths degrade gracefully on Apple Metal GPUs. */
#include "f4_runtime.h"
#include <stdint.h>

typedef struct F4GfsdkDummyCtx { uint32_t magic; } F4GfsdkDummyCtx;
static F4GfsdkDummyCtx g_ssao_ctx = { 0x5353414Fu };

int f4_shim_GFSDK_SSAO_CreateContext_D3D11(void *dev, void **pp_ctx, const void *heap, uint64_t ver) {
    (void)dev; (void)heap; (void)ver;
    if (pp_ctx) *pp_ctx = &g_ssao_ctx;
    return 0; /* GFSDK_SSAO_OK */
}

int f4_shim_GFSDK_GodraysLib_OpenDX(uint32_t ver, void **pp_ctx, void *dev, uint32_t flags, void *alloc) {
    (void)ver; (void)dev; (void)flags; (void)alloc;
    if (pp_ctx) *pp_ctx = &g_ssao_ctx;
    return 0;
}

int f4_shim_GFSDK_GodraysLib_Close(void *ctx) { (void)ctx; return 0; }
int f4_shim_GFSDK_GodraysLib_BeginAccumulation(void *ctx) { (void)ctx; return 0; }
int f4_shim_GFSDK_GodraysLib_EndAccumulation(void *ctx) { (void)ctx; return 0; }
int f4_shim_GFSDK_GodraysLib_RenderVolume(void *ctx) { (void)ctx; return 0; }
int f4_shim_GFSDK_GodraysLib_ApplyLighting(void *ctx) { (void)ctx; return 0; }
int f4_shim_GFSDK_GodraysLib_GetInternalDepth(void *ctx, void **out_dsv) {
    (void)ctx;
    if (out_dsv) *out_dsv = NULL;
    return 0;
}
int f4_shim_GFSDK_GodraysLib_SetDebugMode(void *ctx, uint32_t mode) { (void)ctx; (void)mode; return 0; }

/* NVIDIA NVAPI shims: report NVAPI unavailable on Apple Silicon so Fallout 4 cleanly uses standard D3D11/Metal paths */
int f4_shim_NvAPI_Initialize(void) { return -1; }
int f4_shim_NvAPI_Unload(void) { return 0; }
int f4_shim_NvAPI_EnumPhysicalGPUs(void **handles, uint32_t *count) {
    (void)handles;
    if (count) *count = 0;
    return -1;
}
