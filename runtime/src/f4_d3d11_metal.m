#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include "f4_runtime.h"
#include <dlfcn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static F4RenderBackend g_active_backend = F4_BACKEND_METAL_NATIVE;
static void *g_dxmt_lib = NULL;
static __weak CAMetalLayer *g_metal_layer = nil;
static uint32_t g_layer_w = 1920, g_layer_h = 1080;

void f4_d3d11_bind_window_layer(void *ca_metal_layer, uint32_t width, uint32_t height) {
    g_metal_layer = (__bridge CAMetalLayer *)ca_metal_layer;
    if (width > 0) g_layer_w = width;
    if (height > 0) g_layer_h = height;
    if (g_metal_layer) {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (dev) g_metal_layer.device = dev;
        g_metal_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        g_metal_layer.framebufferOnly = YES;
        g_metal_layer.drawableSize = CGSizeMake(g_layer_w, g_layer_h);
    }
}

void *f4_d3d11_get_window_layer(void) {
    return (__bridge void *)g_metal_layer;
}

int f4_d3d11_init_backend(F4RenderBackend requested) {
    if (requested == F4_BACKEND_DXMT || requested == F4_BACKEND_AUTO) {
        const char *dxmt_env = getenv("MACFO4_DXMT_DYLIB");
        if (dxmt_env && *dxmt_env) {
            g_dxmt_lib = dlopen(dxmt_env, RTLD_NOW | RTLD_LOCAL);
        }
        if (g_dxmt_lib) {
            g_active_backend = F4_BACKEND_DXMT;
            return 0;
        }
    }
    g_active_backend = F4_BACKEND_METAL_NATIVE;
    return 0;
}

F4RenderBackend f4_d3d11_active_backend(void) {
    return g_active_backend;
}

const char *f4_d3d11_backend_name(F4RenderBackend backend) {
    switch (backend) {
        case F4_BACKEND_DXMT: return "DXMT (D3D11 on Metal 3)";
        case F4_BACKEND_METAL_NATIVE: return "Native Metal + Rust f4-dxbc";
        default: return "Auto (Native Metal / DXMT)";
    }
}

/* ---- Minimal COM-ABI Metal-backed D3D11 / DXGI objects ---- */
typedef struct F4ComObj {
    void **vtbl;
    _Atomic uint32_t ref_count;
} F4ComObj;

static int32_t com_qi(void *self, const void *riid, void **ppv) {
    (void)riid;
    if (!ppv) return (int32_t)0x80070057u;
    F4ComObj *o = (F4ComObj *)self;
    atomic_fetch_add(&o->ref_count, 1);
    *ppv = self;
    return 0;
}

static uint32_t com_addref(void *self) {
    return atomic_fetch_add(&((F4ComObj *)self)->ref_count, 1) + 1;
}

static uint32_t com_release(void *self) {
    F4ComObj *o = (F4ComObj *)self;
    uint32_t prev = atomic_fetch_sub(&o->ref_count, 1);
    if (prev <= 1) {
        f4_rust_free(o);
        return 0;
    }
    return prev - 1;
}

typedef struct F4MetalDeviceObj {
    F4ComObj base;
    void *mtl_device;      /* retained id<MTLDevice> */
    void *mtl_queue;       /* retained id<MTLCommandQueue> */
    uint32_t shader_count;
} F4MetalDeviceObj;

typedef struct F4MetalContextObj {
    F4ComObj base;
    F4MetalDeviceObj *dev;
    float clear_color[4];
} F4MetalContextObj;

typedef struct F4MetalSwapChainObj {
    F4ComObj base;
    F4MetalDeviceObj *dev;
    uint32_t width, height;
    uint64_t frames_presented;
} F4MetalSwapChainObj;

typedef struct F4MetalShaderObj {
    F4ComObj base;
    void *mtl_library;  /* retained id<MTLLibrary> */
    void *mtl_function; /* retained id<MTLFunction> */
    F4DxbcShaderInfo info;
} F4MetalShaderObj;

static int32_t mtl_create_shader_internal(
    F4MetalDeviceObj *dev,
    const uint8_t *bytecode,
    size_t len,
    const char *entry_name,
    void **pp_shader
) {
    if (!dev || !bytecode || len < 32 || !pp_shader) return (int32_t)0x80070057u;
    @autoreleasepool {
        const F4RuntimeConfig *cfg = f4_runtime_get_config();
        const char *cache_dir = (cfg && cfg->shader_cache_dir[0]) ? cfg->shader_cache_dir : NULL;
        char *msl_str = NULL;
        size_t msl_len = 0;
        F4DxbcShaderInfo info;
        if (f4_dxbc_translate_to_msl_rust(bytecode, len, cache_dir, &msl_str, &msl_len, &info) != 0) {
            return (int32_t)0x80004005u;
        }
        id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
        NSString *src = [[NSString alloc] initWithBytes:msl_str length:msl_len encoding:NSUTF8StringEncoding];
        f4_rust_free_string(msl_str);

        NSError *err = nil;
        MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
        id<MTLLibrary> lib = [mdev newLibraryWithSource:src options:opts error:&err];
        if (!lib) {
            fprintf(stderr, "[f4_metal] shader compile warning: %s\n", err.localizedDescription.UTF8String);
            return (int32_t)0x80004005u;
        }
        id<MTLFunction> fn = [lib newFunctionWithName:[NSString stringWithUTF8String:entry_name]];
        F4MetalShaderObj *sh = (F4MetalShaderObj *)f4_rust_calloc(1, sizeof(F4MetalShaderObj));
        static void *kShaderVtbl[4] = { (void *)com_qi, (void *)com_addref, (void *)com_release, NULL };
        sh->base.vtbl = kShaderVtbl;
        sh->base.ref_count = 1;
        sh->mtl_library = (__bridge_retained void *)lib;
        sh->mtl_function = fn ? (__bridge_retained void *)fn : NULL;
        sh->info = info;
        dev->shader_count++;
        *pp_shader = sh;
        return 0;
    }
}

static int32_t dev_create_vs(void *self, const void *bc, size_t len, void *cls, void **out_vs) {
    (void)cls;
    return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_vs_main", out_vs);
}

static int32_t dev_create_ps(void *self, const void *bc, size_t len, void *cls, void **out_ps) {
    (void)cls;
    return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_ps_main", out_ps);
}

static int32_t dev_create_cs(void *self, const void *bc, size_t len, void *cls, void **out_cs) {
    (void)cls;
    return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_cs_main", out_cs);
}

static int32_t dev_stub_ok(void *self) { (void)self; return 0; }

static int32_t swapchain_present(void *self, uint32_t sync_interval, uint32_t flags) {
    (void)sync_interval; (void)flags;
    F4MetalSwapChainObj *sc = (F4MetalSwapChainObj *)self;
    if (!sc || !sc->dev) return 0;
    @autoreleasepool {
        CAMetalLayer *layer = g_metal_layer;
        if (layer) {
            id<CAMetalDrawable> drawable = [layer nextDrawable];
            if (drawable) {
                id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)sc->dev->mtl_queue;
                id<MTLCommandBuffer> cb = [q commandBuffer];
                MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
                rpd.colorAttachments[0].texture = drawable.texture;
                rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
                rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
                rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.05, 0.08, 0.06, 1.0);
                id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
                [enc endEncoding];
                [cb presentDrawable:drawable];
                [cb commit];
            }
        }
        sc->frames_presented++;
    }
    return 0;
}

/* vtables matching COM slot ordering for IUnknown + D3D11/DXGI key methods */
static void *g_dev_vtbl[48];
static void *g_ctx_vtbl[120];
static void *g_sc_vtbl[20];
static void *g_factory_vtbl[16];
static int g_vtbls_init = 0;

static void init_d3d11_vtables(void) {
    if (g_vtbls_init) return;
    for (int i = 0; i < 48; ++i) g_dev_vtbl[i] = (void *)dev_stub_ok;
    g_dev_vtbl[0] = (void *)com_qi;
    g_dev_vtbl[1] = (void *)com_addref;
    g_dev_vtbl[2] = (void *)com_release;
    g_dev_vtbl[12] = (void *)dev_create_vs; /* ID3D11Device::CreateVertexShader */
    g_dev_vtbl[15] = (void *)dev_create_ps; /* ID3D11Device::CreatePixelShader */
    g_dev_vtbl[18] = (void *)dev_create_cs; /* ID3D11Device::CreateComputeShader */

    for (int i = 0; i < 120; ++i) g_ctx_vtbl[i] = (void *)dev_stub_ok;
    g_ctx_vtbl[0] = (void *)com_qi;
    g_ctx_vtbl[1] = (void *)com_addref;
    g_ctx_vtbl[2] = (void *)com_release;

    for (int i = 0; i < 20; ++i) g_sc_vtbl[i] = (void *)dev_stub_ok;
    g_sc_vtbl[0] = (void *)com_qi;
    g_sc_vtbl[1] = (void *)com_addref;
    g_sc_vtbl[2] = (void *)com_release;
    g_sc_vtbl[8] = (void *)swapchain_present; /* IDXGISwapChain::Present */

    for (int i = 0; i < 16; ++i) g_factory_vtbl[i] = (void *)dev_stub_ok;
    g_factory_vtbl[0] = (void *)com_qi;
    g_factory_vtbl[1] = (void *)com_addref;
    g_factory_vtbl[2] = (void *)com_release;
    g_vtbls_init = 1;
}

int32_t f4_shim_CreateDXGIFactory(const void *riid, void **pp_factory) {
    (void)riid;
    init_d3d11_vtables();
    if (!pp_factory) return (int32_t)0x80070057u;
    F4ComObj *f = (F4ComObj *)f4_rust_calloc(1, sizeof(F4ComObj));
    f->vtbl = g_factory_vtbl;
    f->ref_count = 1;
    *pp_factory = f;
    return 0;
}

int32_t f4_shim_CreateDXGIFactory1(const void *riid, void **pp_factory) {
    return f4_shim_CreateDXGIFactory(riid, pp_factory);
}

int32_t f4_shim_D3D11CreateDevice(
    void *adapter, int driver_type, void *sw, uint32_t flags,
    const int *feature_levels, uint32_t fl_count, uint32_t sdk_ver,
    void **pp_device, int *out_fl, void **pp_ctx
) {
    (void)adapter; (void)driver_type; (void)sw; (void)flags;
    (void)feature_levels; (void)fl_count; (void)sdk_ver;
    init_d3d11_vtables();
    @autoreleasepool {
        id<MTLDevice> mdev = MTLCreateSystemDefaultDevice();
        if (!mdev) return (int32_t)0x80004005u;
        id<MTLCommandQueue> q = [mdev newCommandQueue];
        F4MetalDeviceObj *dev = (F4MetalDeviceObj *)f4_rust_calloc(1, sizeof(F4MetalDeviceObj));
        dev->base.vtbl = g_dev_vtbl;
        dev->base.ref_count = 1;
        dev->mtl_device = (__bridge_retained void *)mdev;
        dev->mtl_queue = (__bridge_retained void *)q;

        F4MetalContextObj *ctx = (F4MetalContextObj *)f4_rust_calloc(1, sizeof(F4MetalContextObj));
        ctx->base.vtbl = g_ctx_vtbl;
        ctx->base.ref_count = 1;
        ctx->dev = dev;

        if (pp_device) *pp_device = dev;
        if (pp_ctx) *pp_ctx = ctx;
        if (out_fl) *out_fl = 0xb000; /* D3D_FEATURE_LEVEL_11_0 */
        return 0;
    }
}

int32_t f4_shim_D3D11CreateDeviceAndSwapChain(
    void *adapter, int driver_type, void *sw, uint32_t flags,
    const int *feature_levels, uint32_t fl_count, uint32_t sdk_ver,
    const void *sc_desc, void **pp_sc, void **pp_device, int *out_fl, void **pp_ctx
) {
    (void)sc_desc;
    void *dev = NULL;
    int32_t hr = f4_shim_D3D11CreateDevice(
        adapter, driver_type, sw, flags, feature_levels, fl_count, sdk_ver,
        &dev, out_fl, pp_ctx
    );
    if (hr != 0) return hr;
    if (pp_device) *pp_device = dev;
    if (pp_sc) {
        F4MetalSwapChainObj *sc = (F4MetalSwapChainObj *)f4_rust_calloc(1, sizeof(F4MetalSwapChainObj));
        sc->base.vtbl = g_sc_vtbl;
        sc->base.ref_count = 1;
        sc->dev = (F4MetalDeviceObj *)dev;
        sc->width = g_layer_w;
        sc->height = g_layer_h;
        *pp_sc = sc;
    }
    return 0;
}

/* End-to-end GPU verification: translates DXBC -> MSL via Rust and compiles on live Apple Silicon Metal GPU */
int f4_metal_compile_dxbc_smoke(const uint8_t *dxbc, size_t len, char *err_buf, size_t err_cap) {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) {
            if (err_buf && err_cap) snprintf(err_buf, err_cap, "no Metal GPU device available");
            return -1;
        }
        char *msl = NULL;
        size_t msl_len = 0;
        F4DxbcShaderInfo info;
        if (f4_dxbc_translate_to_msl_rust(dxbc, len, NULL, &msl, &msl_len, &info) != 0) {
            if (err_buf && err_cap) snprintf(err_buf, err_cap, "Rust DXBC->MSL translation failed");
            return -2;
        }
        NSString *src = [[NSString alloc] initWithBytes:msl length:msl_len encoding:NSUTF8StringEncoding];
        f4_rust_free_string(msl);
        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:src options:nil error:&err];
        if (!lib) {
            if (err_buf && err_cap) {
                snprintf(err_buf, err_cap, "Metal compile error: %s", err.localizedDescription.UTF8String);
            }
            return -3;
        }
        const char *entry = (info.stage == 1) ? "f4_vs_main" : (info.stage == 5 ? "f4_cs_main" : "f4_ps_main");
        id<MTLFunction> fn = [lib newFunctionWithName:[NSString stringWithUTF8String:entry]];
        if (!fn) {
            if (err_buf && err_cap) snprintf(err_buf, err_cap, "missing entry point %s", entry);
            return -4;
        }
        return 0;
    }
}
