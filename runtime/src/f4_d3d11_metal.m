#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include "f4_runtime.h"
#include "f4_frame_pacing.h"
#include <dlfcn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Runtime-bound MetalFX Spatial Scaler protocols (zero hard-link failures, full GPU MetalFX on macOS 14+) */
@protocol F4MTLFXSpatialScaler <NSObject>
@property (nonatomic, retain) id<MTLTexture> colorTexture;
@property (nonatomic, retain) id<MTLTexture> outputTexture;
@property (nonatomic) NSUInteger inputContentWidth;
@property (nonatomic) NSUInteger inputContentHeight;
@property (nonatomic, readonly) MTLTextureUsage colorTextureUsage;
@property (nonatomic, readonly) MTLTextureUsage outputTextureUsage;
- (void)encodeToCommandBuffer:(id<MTLCommandBuffer>)commandBuffer;
@end

@interface F4MTLFXSpatialScalerDescStub : NSObject
@property (nonatomic) NSUInteger inputWidth;
@property (nonatomic) NSUInteger inputHeight;
@property (nonatomic) NSUInteger outputWidth;
@property (nonatomic) NSUInteger outputHeight;
@property (nonatomic) MTLPixelFormat colorTextureFormat;
@property (nonatomic) MTLPixelFormat outputTextureFormat;
@property (nonatomic) NSInteger colorProcessingMode;
- (id<F4MTLFXSpatialScaler>)newSpatialScalerWithDevice:(id<MTLDevice>)device;
@end

static F4RenderBackend g_active_backend = F4_BACKEND_METAL_NATIVE;
static void *g_dxmt_lib = NULL;
static void *g_metalfx_lib = NULL;
static __weak CAMetalLayer *g_metal_layer = nil;
static uint32_t g_layer_w = 1920, g_layer_h = 1080;
static _Atomic uint64_t g_total_frames_presented = 0;

/* ---- D3D11 ABI structs matching Windows x64 / wincompat/d3d11.h ---- */
typedef struct F4D3D11BufferDesc {
    uint32_t ByteWidth;
    uint32_t Usage;
    uint32_t BindFlags;
    uint32_t CPUAccessFlags;
    uint32_t MiscFlags;
    uint32_t StructureByteStride;
} F4D3D11BufferDesc;

typedef struct F4D3D11Texture2DDesc {
    uint32_t Width, Height, MipLevels, ArraySize;
    uint32_t Format;
    uint32_t SampleCount, SampleQuality;
    uint32_t Usage;
    uint32_t BindFlags, CPUAccessFlags, MiscFlags;
} F4D3D11Texture2DDesc;

typedef struct F4D3D11SubresourceData {
    const void *pSysMem;
    uint32_t SysMemPitch;
    uint32_t SysMemSlicePitch;
} F4D3D11SubresourceData;

typedef struct F4D3D11MappedSubresource {
    void *pData;
    uint32_t RowPitch;
    uint32_t DepthPitch;
} F4D3D11MappedSubresource;

typedef struct F4D3D11InputElementDesc {
    const char *SemanticName;
    uint32_t SemanticIndex;
    uint32_t Format;
    uint32_t InputSlot;
    uint32_t AlignedByteOffset;
    uint32_t InputSlotClass;
    uint32_t InstanceDataStepRate;
} F4D3D11InputElementDesc;

typedef struct F4D3D11Viewport {
    float TopLeftX, TopLeftY, Width, Height, MinDepth, MaxDepth;
} F4D3D11Viewport;

typedef struct F4D3D11Rect {
    int32_t left, top, right, bottom;
} F4D3D11Rect;

typedef struct F4D3D11SamplerDesc {
    uint32_t Filter;
    uint32_t AddressU, AddressV, AddressW;
    float MipLODBias;
    uint32_t MaxAnisotropy;
    uint32_t ComparisonFunc;
    float BorderColor[4];
    float MinLOD, MaxLOD;
} F4D3D11SamplerDesc;

typedef struct F4D3D11DepthStencilDesc {
    int32_t DepthEnable;
    uint32_t DepthWriteMask;
    uint32_t DepthFunc;
    int32_t StencilEnable;
    uint8_t StencilReadMask;
    uint8_t StencilWriteMask;
} F4D3D11DepthStencilDesc;

typedef struct F4D3D11RTBlendDesc {
    int32_t BlendEnable;
    uint32_t SrcBlend, DestBlend, BlendOp;
    uint32_t SrcBlendAlpha, DestBlendAlpha, BlendOpAlpha;
    uint8_t RenderTargetWriteMask;
} F4D3D11RTBlendDesc;

typedef struct F4D3D11BlendDesc {
    int32_t AlphaToCoverageEnable;
    int32_t IndependentBlendEnable;
    F4D3D11RTBlendDesc RenderTarget[8];
} F4D3D11BlendDesc;

typedef struct F4D3D11RasterizerDesc {
    uint32_t FillMode;
    uint32_t CullMode;
    int32_t FrontCounterClockwise;
    int32_t DepthBias;
    float DepthBiasClamp;
    float SlopeScaledDepthBias;
    int32_t DepthClipEnable;
    int32_t ScissorEnable;
    int32_t MultisampleEnable;
    int32_t AntialiasedLineEnable;
} F4D3D11RasterizerDesc;

/* ---- Public Layer & Backend Controls ---- */
void f4_d3d11_bind_window_layer(void *ca_metal_layer, uint32_t width, uint32_t height) {
    g_metal_layer = (__bridge CAMetalLayer *)ca_metal_layer;
    if (width > 0) g_layer_w = width;
    if (height > 0) g_layer_h = height;
    if (g_metal_layer) {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (dev) g_metal_layer.device = dev;
        g_metal_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        g_metal_layer.framebufferOnly = NO;
        g_metal_layer.drawableSize = CGSizeMake(g_layer_w, g_layer_h);
    }
}

void *f4_d3d11_get_window_layer(void) {
    return (__bridge void *)g_metal_layer;
}

int f4_d3d11_init_backend(F4RenderBackend requested) {
    if (!g_metalfx_lib) {
        g_metalfx_lib = dlopen("/System/Library/Frameworks/MetalFX.framework/MetalFX", RTLD_LAZY | RTLD_LOCAL);
    }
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
        case F4_BACKEND_METAL_NATIVE: return "Native Metal 3 + Rust f4-dxbc";
        default: return "Auto (Native Metal 3 / DXMT)";
    }
}

int f4_d3d11_metalfx_available(void) {
    if (!g_metalfx_lib) {
        g_metalfx_lib = dlopen("/System/Library/Frameworks/MetalFX.framework/MetalFX", RTLD_LAZY | RTLD_LOCAL);
    }
    return NSClassFromString(@"MTLFXSpatialScalerDescriptor") != nil ? 1 : 0;
}

uint64_t f4_d3d11_frames_presented(void) {
    return atomic_load(&g_total_frames_presented);
}

int f4_d3d11_render_boot_frame(float r, float g, float b) {
    @autoreleasepool {
        CAMetalLayer *layer = g_metal_layer;
        if (!layer) return -1;
        id<MTLDevice> dev = layer.device ?: MTLCreateSystemDefaultDevice();
        if (!dev) return -2;
        layer.device = dev;
        id<CAMetalDrawable> drawable = [layer nextDrawable];
        if (!drawable) return -3;
        id<MTLCommandQueue> q = [dev newCommandQueue];
        if (!q) return -4;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = drawable.texture;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(r, g, b, 1.0);
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        [enc endEncoding];
        [cb presentDrawable:drawable];
        [cb commit];
        return 0;
    }
}

/* ---- COM Base & Resource Kind Tags ---- */
typedef enum F4ComKind {
    F4_COM_GENERIC = 0,
    F4_COM_DEVICE = 1,
    F4_COM_CONTEXT = 2,
    F4_COM_SWAPCHAIN = 3,
    F4_COM_BUFFER = 4,
    F4_COM_TEXTURE2D = 5,
    F4_COM_VIEW = 6,
    F4_COM_SHADER = 7,
    F4_COM_INPUT_LAYOUT = 8,
    F4_COM_SAMPLER = 9,
    F4_COM_DEPTH_STENCIL = 10,
    F4_COM_BLEND = 11,
    F4_COM_RASTERIZER = 12,
    F4_COM_CMDLIST = 13
} F4ComKind;

typedef struct F4ComObj {
    void **vtbl;
    _Atomic uint32_t ref_count;
    F4ComKind kind;
    void (*destroy_fn)(void *);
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
    if (!self) return 0;
    return atomic_fetch_add(&((F4ComObj *)self)->ref_count, 1) + 1;
}

static uint32_t com_release(void *self) {
    if (!self) return 0;
    F4ComObj *o = (F4ComObj *)self;
    uint32_t prev = atomic_fetch_sub(&o->ref_count, 1);
    if (prev <= 1) {
        if (o->destroy_fn) o->destroy_fn(o);
        f4_rust_free(o);
        return 0;
    }
    return prev - 1;
}

/* ---- Metal-backed D3D11 Object Types ---- */
#define F4_MAX_PSO_CACHE 128
#define F4_MAX_CSO_CACHE 32
#define F4_MAX_RTV 8
#define F4_MAX_VB 8
#define F4_MAX_BIND 4

typedef struct F4RenderPsoEntry {
    uint64_t key;
    void *pso; /* retained id<MTLRenderPipelineState> */
} F4RenderPsoEntry;

typedef struct F4ComputePsoEntry {
    uint64_t key;
    void *cso; /* retained id<MTLComputePipelineState> */
} F4ComputePsoEntry;

typedef struct F4MetalDeviceObj {
    F4ComObj base;
    void *mtl_device;       /* retained id<MTLDevice> */
    void *mtl_queue;        /* retained id<MTLCommandQueue> */
    void *dummy_cbuf;       /* retained id<MTLBuffer> (4KB zeros) */
    void *dummy_tex;        /* retained id<MTLTexture> (1x1 RGBA8) */
    void *dummy_sampler;    /* retained id<MTLSamplerState> */
    F4RenderPsoEntry pso_cache[F4_MAX_PSO_CACHE];
    uint32_t pso_count;
    F4ComputePsoEntry cso_cache[F4_MAX_CSO_CACHE];
    uint32_t cso_count;
    uint32_t shader_count;
    uint64_t draw_calls;
    uint64_t dispatch_calls;
    uint64_t deferred_replays;
} F4MetalDeviceObj;

typedef struct F4MetalBufferObj {
    F4ComObj base;
    void *mtl_buffer; /* retained id<MTLBuffer> */
    uint32_t byte_width;
    uint32_t bind_flags;
    uint32_t stride;
} F4MetalBufferObj;

typedef struct F4MetalTexture2DObj {
    F4ComObj base;
    void *mtl_texture; /* retained id<MTLTexture> */
    uint32_t width, height, mip_levels, array_size;
    uint32_t dxgi_format;
    MTLPixelFormat mtl_format;
    uint32_t bind_flags;
} F4MetalTexture2DObj;

typedef struct F4MetalViewObj {
    F4ComObj base;
    F4ComObj *resource; /* retained F4MetalTexture2DObj or F4MetalBufferObj */
    uint32_t view_kind; /* 1=SRV, 2=RTV, 3=DSV, 4=UAV */
} F4MetalViewObj;

typedef struct F4MetalShaderObj {
    F4ComObj base;
    void *mtl_library;  /* retained id<MTLLibrary> (compiled lazily on first bind/draw) */
    void *mtl_function; /* retained id<MTLFunction> */
    uint8_t *dxbc_copy;
    size_t dxbc_len;
    char entry_name[24];
    int compiled;
    F4DxbcShaderInfo info;
} F4MetalShaderObj;

typedef struct F4MetalInputLayoutObj {
    F4ComObj base;
    F4D3D11InputElementDesc elems[16];
    uint32_t count;
} F4MetalInputLayoutObj;

typedef struct F4MetalSamplerObj {
    F4ComObj base;
    void *mtl_sampler; /* retained id<MTLSamplerState> */
} F4MetalSamplerObj;

typedef struct F4MetalDepthStencilObj {
    F4ComObj base;
    void *mtl_dss; /* retained id<MTLDepthStencilState> */
} F4MetalDepthStencilObj;

typedef struct F4MetalBlendObj {
    F4ComObj base;
    int blend_enable;
    uint32_t src_blend, dst_blend, blend_op;
} F4MetalBlendObj;

typedef struct F4MetalRasterizerObj {
    F4ComObj base;
    MTLCullMode cull_mode;
    MTLTriangleFillMode fill_mode;
    int scissor_enable;
} F4MetalRasterizerObj;

/* ---- Deferred Command List Recording ---- */
typedef enum F4CmdOp {
    F4_CMD_CLEAR_RTV = 1,
    F4_CMD_CLEAR_DSV = 2,
    F4_CMD_SET_RTV = 3,
    F4_CMD_SET_VP = 4,
    F4_CMD_SET_VS = 5,
    F4_CMD_SET_PS = 6,
    F4_CMD_SET_CS = 7,
    F4_CMD_SET_IL = 8,
    F4_CMD_SET_VB = 9,
    F4_CMD_SET_IB = 10,
    F4_CMD_SET_TOPO = 11,
    F4_CMD_SET_CB = 12,
    F4_CMD_SET_SRV = 13,
    F4_CMD_SET_SAMPLER = 14,
    F4_CMD_SET_UAV = 15,
    F4_CMD_DRAW = 16,
    F4_CMD_DRAW_INDEXED = 17,
    F4_CMD_DRAW_INSTANCED = 18,
    F4_CMD_DRAW_INDEXED_INSTANCED = 19,
    F4_CMD_DISPATCH = 20,
    F4_CMD_COPY_RESOURCE = 21
} F4CmdOp;

typedef struct F4DeferredCmd {
    F4CmdOp op;
    uint32_t a, b, c, d, e;
    float f[4];
    void *ptrs[8];
} F4DeferredCmd;

typedef struct F4MetalCommandListObj {
    F4ComObj base;
    F4DeferredCmd *cmds;
    uint32_t count;
    uint32_t cap;
} F4MetalCommandListObj;

typedef struct F4MetalContextObj {
    F4ComObj base;
    F4MetalDeviceObj *dev;
    int is_deferred;
    F4DeferredCmd *rec_cmds;
    uint32_t rec_count, rec_cap;

    /* Bound pipeline state */
    F4MetalShaderObj *vs, *ps, *cs;
    F4MetalInputLayoutObj *il;
    F4MetalBufferObj *vbs[F4_MAX_VB];
    uint32_t vb_strides[F4_MAX_VB];
    uint32_t vb_offsets[F4_MAX_VB];
    F4MetalBufferObj *ib;
    uint32_t ib_format; /* 42 = R32_UINT, 57 = R16_UINT */
    uint32_t ib_offset;
    uint32_t topology;  /* D3D11_PRIMITIVE_TOPOLOGY (4 = TRIANGLELIST) */

    F4MetalBufferObj *vs_cbs[F4_MAX_BIND];
    F4MetalBufferObj *ps_cbs[F4_MAX_BIND];
    F4MetalBufferObj *cs_cbs[F4_MAX_BIND];
    F4MetalViewObj *vs_srvs[F4_MAX_BIND];
    F4MetalViewObj *ps_srvs[F4_MAX_BIND];
    F4MetalViewObj *cs_srvs[F4_MAX_BIND];
    F4MetalSamplerObj *vs_samps[F4_MAX_BIND];
    F4MetalSamplerObj *ps_samps[F4_MAX_BIND];
    F4MetalSamplerObj *cs_samps[F4_MAX_BIND];
    F4MetalViewObj *cs_uavs[2];

    F4MetalViewObj *rtvs[F4_MAX_RTV];
    uint32_t rtv_count;
    F4MetalViewObj *dsv;
    F4MetalBlendObj *blend;
    F4MetalDepthStencilObj *dss;
    F4MetalRasterizerObj *rast;

    F4D3D11Viewport viewport;
    int has_viewport;
    F4D3D11Rect scissor;
    int has_scissor;

    /* Pending clear state folded into next render pass or executed immediately */
    int pending_rt_clear[F4_MAX_RTV];
    float pending_rt_color[F4_MAX_RTV][4];
    int pending_dsv_clear;
    float pending_depth_val;
    uint8_t pending_stencil_val;
} F4MetalContextObj;

typedef struct F4MetalSwapChainObj {
    F4ComObj base;
    F4MetalDeviceObj *dev;
    F4MetalTexture2DObj *backbuffer;
    void *metalfx_scaler; /* retained id<F4MTLFXSpatialScaler> */
    uint32_t mfx_in_w, mfx_in_h, mfx_out_w, mfx_out_h;
    uint32_t width, height;
    uint64_t frames_presented;
} F4MetalSwapChainObj;

/* ---- Destructors ---- */
static void destroy_device(void *raw) {
    F4MetalDeviceObj *d = (F4MetalDeviceObj *)raw;
    @autoreleasepool {
        for (uint32_t i = 0; i < d->pso_count; ++i) {
            if (d->pso_cache[i].pso) CFBridgingRelease(d->pso_cache[i].pso);
        }
        for (uint32_t i = 0; i < d->cso_count; ++i) {
            if (d->cso_cache[i].cso) CFBridgingRelease(d->cso_cache[i].cso);
        }
        if (d->dummy_sampler) CFBridgingRelease(d->dummy_sampler);
        if (d->dummy_tex) CFBridgingRelease(d->dummy_tex);
        if (d->dummy_cbuf) CFBridgingRelease(d->dummy_cbuf);
        if (d->mtl_queue) CFBridgingRelease(d->mtl_queue);
        if (d->mtl_device) CFBridgingRelease(d->mtl_device);
    }
}

static void destroy_buffer(void *raw) {
    F4MetalBufferObj *b = (F4MetalBufferObj *)raw;
    @autoreleasepool { if (b->mtl_buffer) CFBridgingRelease(b->mtl_buffer); }
}

static void destroy_tex2d(void *raw) {
    F4MetalTexture2DObj *t = (F4MetalTexture2DObj *)raw;
    @autoreleasepool { if (t->mtl_texture) CFBridgingRelease(t->mtl_texture); }
}

static void destroy_view(void *raw) {
    F4MetalViewObj *v = (F4MetalViewObj *)raw;
    if (v->resource) com_release(v->resource);
}

static void destroy_shader(void *raw) {
    F4MetalShaderObj *s = (F4MetalShaderObj *)raw;
    if (s->dxbc_copy) {
        free(s->dxbc_copy);
        s->dxbc_copy = NULL;
    }
    @autoreleasepool {
        if (s->mtl_function) CFBridgingRelease(s->mtl_function);
        if (s->mtl_library) CFBridgingRelease(s->mtl_library);
    }
}

static void mtl_ensure_shader_compiled(F4MetalDeviceObj *dev, F4MetalShaderObj *sh) {
    if (!dev || !sh || sh->compiled) return;
    sh->compiled = 1;
    if (!sh->dxbc_copy || sh->dxbc_len < 32) return;
    @autoreleasepool {
        const F4RuntimeConfig *cfg = f4_runtime_get_config();
        const char *cache_dir = (cfg && cfg->shader_cache_dir[0]) ? cfg->shader_cache_dir : NULL;
        char *msl_str = NULL;
        size_t msl_len = 0;
        F4DxbcShaderInfo info;
        if (f4_dxbc_translate_to_msl_rust(sh->dxbc_copy, sh->dxbc_len, cache_dir, &msl_str, &msl_len, &info) == 0) {
            id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
            NSString *src = [[NSString alloc] initWithBytes:msl_str length:msl_len encoding:NSUTF8StringEncoding];
            f4_rust_free_string(msl_str);
            NSError *err = nil;
            MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
            id<MTLLibrary> lib = [mdev newLibraryWithSource:src options:opts error:&err];
            if (lib) {
                id<MTLFunction> fn = [lib newFunctionWithName:[NSString stringWithUTF8String:sh->entry_name]];
                sh->mtl_library = (__bridge_retained void *)lib;
                sh->mtl_function = fn ? (__bridge_retained void *)fn : NULL;
                sh->info = info;
            } else {
                fprintf(stderr, "[f4_metal] shader compile warning: %s\n", err.localizedDescription.UTF8String);
            }
        }
    }
    free(sh->dxbc_copy);
    sh->dxbc_copy = NULL;
    sh->dxbc_len = 0;
}

static void destroy_sampler(void *raw) {
    F4MetalSamplerObj *s = (F4MetalSamplerObj *)raw;
    @autoreleasepool { if (s->mtl_sampler) CFBridgingRelease(s->mtl_sampler); }
}

static void destroy_dss(void *raw) {
    F4MetalDepthStencilObj *s = (F4MetalDepthStencilObj *)raw;
    @autoreleasepool { if (s->mtl_dss) CFBridgingRelease(s->mtl_dss); }
}

static void destroy_cmdlist(void *raw) {
    F4MetalCommandListObj *cl = (F4MetalCommandListObj *)raw;
    if (cl->cmds) f4_rust_free(cl->cmds);
}

static void destroy_context(void *raw) {
    F4MetalContextObj *c = (F4MetalContextObj *)raw;
    if (c->rec_cmds) f4_rust_free(c->rec_cmds);
}

static void destroy_swapchain(void *raw) {
    F4MetalSwapChainObj *sc = (F4MetalSwapChainObj *)raw;
    @autoreleasepool {
        if (sc->metalfx_scaler) {
            CFBridgingRelease(sc->metalfx_scaler);
            sc->metalfx_scaler = NULL;
        }
    }
    if (sc->backbuffer) com_release(sc->backbuffer);
}

/* ---- Helpers: Format Conversion, Deferred Recording, PSO Cache ---- */
static MTLPixelFormat dxgi_to_mtl(uint32_t dxgi) {
    switch (dxgi) {
        case 2:  return MTLPixelFormatRGBA32Float;
        case 10: return MTLPixelFormatRGBA16Float;
        case 11: return MTLPixelFormatRGBA16Unorm;
        case 24: return MTLPixelFormatRGB10A2Unorm;
        case 26: return MTLPixelFormatRG11B10Float;
        case 28: return MTLPixelFormatRGBA8Unorm;
        case 29: return MTLPixelFormatRGBA8Unorm_sRGB;
        case 34: return MTLPixelFormatRG16Float;
        case 40: return MTLPixelFormatDepth32Float;
        case 41: return MTLPixelFormatR32Float;
        case 45: return MTLPixelFormatDepth32Float_Stencil8;
        case 49: return MTLPixelFormatRG8Unorm;
        case 54: return MTLPixelFormatR16Float;
        case 61: return MTLPixelFormatR8Unorm;
        case 87: return MTLPixelFormatBGRA8Unorm;
        case 91: return MTLPixelFormatBGRA8Unorm_sRGB;
        default: {
            uint32_t mapped = f4_dxgi_to_mtl_pixel_format(dxgi);
            return mapped ? (MTLPixelFormat)mapped : MTLPixelFormatRGBA8Unorm;
        }
    }
}

static MTLVertexFormat dxgi_to_vertex_fmt(uint32_t dxgi) {
    switch (dxgi) {
        case 2:  return MTLVertexFormatFloat4;   /* R32G32B32A32_FLOAT */
        case 6:  return MTLVertexFormatFloat3;   /* R32G32B32_FLOAT */
        case 16: return MTLVertexFormatFloat2;   /* R32G32_FLOAT */
        case 41: return MTLVertexFormatFloat;    /* R32_FLOAT */
        case 28: return MTLVertexFormatUChar4Normalized; /* R8G8B8A8_UNORM */
        default: return MTLVertexFormatFloat4;
    }
}

static uint32_t dxgi_bpp(uint32_t dxgi) {
    switch (dxgi) {
        case 2: return 16;
        case 10: case 11: return 8;
        case 61: return 1;
        case 49: case 54: return 2;
        default: return 4;
    }
}

static void record_cmd(F4MetalContextObj *ctx, const F4DeferredCmd *cmd) {
    if (ctx->rec_count == ctx->rec_cap) {
        uint32_t ncap = ctx->rec_cap ? ctx->rec_cap * 2 : 64;
        ctx->rec_cmds = (F4DeferredCmd *)f4_rust_realloc(ctx->rec_cmds, (size_t)ncap * sizeof(F4DeferredCmd));
        ctx->rec_cap = ncap;
    }
    ctx->rec_cmds[ctx->rec_count++] = *cmd;
}

static uint64_t hash_pso_key(const F4MetalContextObj *ctx) {
    uint64_t h = 0xcbf29ce484222325ULL;
    #define MIX(v) do { h ^= (uint64_t)(v); h *= 0x100000001b3ULL; } while (0)
    MIX((uintptr_t)ctx->vs);
    MIX((uintptr_t)ctx->ps);
    MIX((uintptr_t)ctx->il);
    MIX((uintptr_t)ctx->blend);
    MIX(ctx->rtv_count);
    for (uint32_t i = 0; i < ctx->rtv_count && i < F4_MAX_RTV; ++i) {
        MTLPixelFormat pf = MTLPixelFormatBGRA8Unorm;
        if (ctx->rtvs[i] && ctx->rtvs[i]->resource && ctx->rtvs[i]->resource->kind == F4_COM_TEXTURE2D) {
            pf = ((F4MetalTexture2DObj *)ctx->rtvs[i]->resource)->mtl_format;
        }
        MIX(pf);
    }
    if (ctx->dsv && ctx->dsv->resource && ctx->dsv->resource->kind == F4_COM_TEXTURE2D) {
        MIX(((F4MetalTexture2DObj *)ctx->dsv->resource)->mtl_format);
    }
    #undef MIX
    return h;
}

static id<MTLRenderPipelineState> get_or_build_pso(F4MetalContextObj *ctx) {
    if (!ctx->dev || !ctx->vs) return nil;
    mtl_ensure_shader_compiled(ctx->dev, ctx->vs);
    if (ctx->ps) mtl_ensure_shader_compiled(ctx->dev, ctx->ps);
    if (!ctx->vs->mtl_function) return nil;
    uint64_t key = hash_pso_key(ctx);
    F4MetalDeviceObj *dev = ctx->dev;
    for (uint32_t i = 0; i < dev->pso_count; ++i) {
        if (dev->pso_cache[i].key == key) {
            return (__bridge id<MTLRenderPipelineState>)dev->pso_cache[i].pso;
        }
    }

    id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction = (__bridge id<MTLFunction>)ctx->vs->mtl_function;
    if (ctx->ps && ctx->ps->mtl_function) {
        desc.fragmentFunction = (__bridge id<MTLFunction>)ctx->ps->mtl_function;
    }

    if (ctx->il && ctx->il->count > 0) {
        MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
        uint32_t slot_offsets[F4_MAX_VB] = {0};
        for (uint32_t i = 0; i < ctx->il->count && i < 16; ++i) {
            const F4D3D11InputElementDesc *el = &ctx->il->elems[i];
            uint32_t slot = el->InputSlot < F4_MAX_VB ? el->InputSlot : 0;
            uint32_t off = (el->AlignedByteOffset == 0xffffffffu) ? slot_offsets[slot] : el->AlignedByteOffset;
            vd.attributes[i].format = dxgi_to_vertex_fmt(el->Format);
            vd.attributes[i].offset = off;
            vd.attributes[i].bufferIndex = slot;
            uint32_t sz = (el->Format == 6) ? 12 : (el->Format == 16 ? 8 : (el->Format == 41 || el->Format == 28 ? 4 : 16));
            slot_offsets[slot] = off + sz;
        }
        for (uint32_t s = 0; s < F4_MAX_VB; ++s) {
            uint32_t stride = ctx->vb_strides[s] ? ctx->vb_strides[s] : slot_offsets[s];
            if (stride > 0) {
                vd.layouts[s].stride = stride;
                vd.layouts[s].stepFunction = MTLVertexStepFunctionPerVertex;
            }
        }
        desc.vertexDescriptor = vd;
    }

    uint32_t nrt = ctx->rtv_count > 0 ? ctx->rtv_count : 1;
    for (uint32_t i = 0; i < nrt && i < F4_MAX_RTV; ++i) {
        MTLPixelFormat pf = MTLPixelFormatBGRA8Unorm;
        if (ctx->rtvs[i] && ctx->rtvs[i]->resource && ctx->rtvs[i]->resource->kind == F4_COM_TEXTURE2D) {
            pf = ((F4MetalTexture2DObj *)ctx->rtvs[i]->resource)->mtl_format;
        }
        desc.colorAttachments[i].pixelFormat = pf;
        if (ctx->blend && ctx->blend->blend_enable) {
            desc.colorAttachments[i].blendingEnabled = YES;
            desc.colorAttachments[i].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
            desc.colorAttachments[i].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            desc.colorAttachments[i].sourceAlphaBlendFactor = MTLBlendFactorOne;
            desc.colorAttachments[i].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        }
    }
    if (ctx->dsv && ctx->dsv->resource && ctx->dsv->resource->kind == F4_COM_TEXTURE2D) {
        MTLPixelFormat dpf = ((F4MetalTexture2DObj *)ctx->dsv->resource)->mtl_format;
        desc.depthAttachmentPixelFormat = dpf;
        if (dpf == MTLPixelFormatDepth32Float_Stencil8) {
            desc.stencilAttachmentPixelFormat = dpf;
        }
    }

    NSError *err = nil;
    id<MTLRenderPipelineState> pso = [mdev newRenderPipelineStateWithDescriptor:desc error:&err];
    if (!pso) {
        fprintf(stderr, "[f4_metal] PSO build failed: %s\n", err.localizedDescription.UTF8String);
        return nil;
    }
    if (dev->pso_count < F4_MAX_PSO_CACHE) {
        dev->pso_cache[dev->pso_count].key = key;
        dev->pso_cache[dev->pso_count].pso = (__bridge_retained void *)pso;
        dev->pso_count++;
    }
    return pso;
}

static id<MTLComputePipelineState> get_or_build_cso(F4MetalContextObj *ctx) {
    if (!ctx->dev || !ctx->cs) return nil;
    mtl_ensure_shader_compiled(ctx->dev, ctx->cs);
    if (!ctx->cs->mtl_function) return nil;
    uint64_t key = (uint64_t)(uintptr_t)ctx->cs;
    F4MetalDeviceObj *dev = ctx->dev;
    for (uint32_t i = 0; i < dev->cso_count; ++i) {
        if (dev->cso_cache[i].key == key) {
            return (__bridge id<MTLComputePipelineState>)dev->cso_cache[i].cso;
        }
    }
    id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
    NSError *err = nil;
    id<MTLComputePipelineState> cso = [mdev newComputePipelineStateWithFunction:(__bridge id<MTLFunction>)ctx->cs->mtl_function error:&err];
    if (!cso) {
        fprintf(stderr, "[f4_metal] Compute PSO build failed: %s\n", err.localizedDescription.UTF8String);
        return nil;
    }
    if (dev->cso_count < F4_MAX_CSO_CACHE) {
        dev->cso_cache[dev->cso_count].key = key;
        dev->cso_cache[dev->cso_count].cso = (__bridge_retained void *)cso;
        dev->cso_count++;
    }
    return cso;
}

static MTLPrimitiveType d3d_topo_to_mtl(uint32_t topo) {
    switch (topo) {
        case 1: return MTLPrimitiveTypePoint;
        case 2: return MTLPrimitiveTypeLine;
        case 3: return MTLPrimitiveTypeLineStrip;
        case 5: return MTLPrimitiveTypeTriangleStrip;
        default: return MTLPrimitiveTypeTriangle;
    }
}

/* ---- Forward-declared vtables ---- */
static void *g_dev_vtbl[48];
static void *g_ctx_vtbl[120];
static void *g_sc_vtbl[20];
static void *g_factory_vtbl[16];
static void *g_adapter_vtbl[16];
static void *g_output_vtbl[16];
static void *g_res_vtbl[12];
static int g_vtbls_init = 0;

/* ---- ID3D11Device methods ---- */
static int32_t dev_stub_ok(void *self) { (void)self; return 0; }

static int32_t dev_create_buffer(void *self, const F4D3D11BufferDesc *desc, const F4D3D11SubresourceData *init, void **out_buf) {
    F4MetalDeviceObj *dev = (F4MetalDeviceObj *)self;
    if (!dev || !desc || !out_buf) return (int32_t)0x80070057u;
    @autoreleasepool {
        id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
        NSUInteger sz = desc->ByteWidth > 0 ? desc->ByteWidth : 16;
        id<MTLBuffer> mb = [mdev newBufferWithLength:sz options:MTLResourceStorageModeShared];
        if (!mb) return (int32_t)0x8007000Eu;
        if (init && init->pSysMem) {
            memcpy(mb.contents, init->pSysMem, sz);
        } else {
            memset(mb.contents, 0, sz);
        }
        F4MetalBufferObj *b = (F4MetalBufferObj *)f4_rust_calloc(1, sizeof(F4MetalBufferObj));
        b->base.vtbl = g_res_vtbl;
        b->base.ref_count = 1;
        b->base.kind = F4_COM_BUFFER;
        b->base.destroy_fn = destroy_buffer;
        b->mtl_buffer = (__bridge_retained void *)mb;
        b->byte_width = (uint32_t)sz;
        b->bind_flags = desc->BindFlags;
        b->stride = desc->StructureByteStride;
        *out_buf = b;
        return 0;
    }
}

typedef struct F4D3D11Texture1DDesc {
    uint32_t Width, MipLevels, ArraySize, Format, Usage, BindFlags, CPUAccessFlags, MiscFlags;
} F4D3D11Texture1DDesc;

typedef struct F4D3D11Texture3DDesc {
    uint32_t Width, Height, Depth, MipLevels, Format, Usage, BindFlags, CPUAccessFlags, MiscFlags;
} F4D3D11Texture3DDesc;

static int32_t dev_create_tex1d(void *self, const F4D3D11Texture1DDesc *desc, const F4D3D11SubresourceData *init, void **out_tex) {
    F4MetalDeviceObj *dev = (F4MetalDeviceObj *)self;
    if (!dev || !desc || !out_tex || desc->Width == 0) return (int32_t)0x80070057u;
    @autoreleasepool {
        id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
        MTLPixelFormat pf = dxgi_to_mtl(desc->Format);
        MTLTextureDescriptor *td = [[MTLTextureDescriptor alloc] init];
        td.textureType = (desc->ArraySize > 1) ? MTLTextureType1DArray : MTLTextureType1D;
        td.pixelFormat = pf;
        td.width = desc->Width;
        td.height = 1;
        td.depth = 1;
        td.mipmapLevelCount = 1;
        td.arrayLength = desc->ArraySize ? desc->ArraySize : 1;
        td.storageMode = MTLStorageModeShared;
        td.usage = MTLTextureUsageShaderRead | ((desc->BindFlags & 0x20u) ? MTLTextureUsageRenderTarget : 0) | ((desc->BindFlags & 0x80u) ? MTLTextureUsageShaderWrite : 0);
        id<MTLTexture> mt = [mdev newTextureWithDescriptor:td];
        if (!mt) {
            td.pixelFormat = MTLPixelFormatRGBA8Unorm;
            mt = [mdev newTextureWithDescriptor:td];
        }
        if (!mt) return (int32_t)0x8007000Eu;
        if (init && init->pSysMem) {
            [mt replaceRegion:MTLRegionMake1D(0, desc->Width) mipmapLevel:0 withBytes:init->pSysMem bytesPerRow:0];
        }
        F4MetalTexture2DObj *t = (F4MetalTexture2DObj *)f4_rust_calloc(1, sizeof(F4MetalTexture2DObj));
        t->base.vtbl = g_res_vtbl;
        t->base.ref_count = 1;
        t->base.kind = F4_COM_TEXTURE2D;
        t->base.destroy_fn = destroy_tex2d;
        t->mtl_texture = (__bridge_retained void *)mt;
        t->width = desc->Width;
        t->height = 1;
        t->mip_levels = 1;
        t->array_size = desc->ArraySize ? desc->ArraySize : 1;
        t->dxgi_format = desc->Format;
        t->mtl_format = td.pixelFormat;
        t->bind_flags = desc->BindFlags;
        *out_tex = t;
        return 0;
    }
}

static int32_t dev_create_tex2d(void *self, const F4D3D11Texture2DDesc *desc, const F4D3D11SubresourceData *init, void **out_tex) {
    F4MetalDeviceObj *dev = (F4MetalDeviceObj *)self;
    if (!dev || !desc || !out_tex || desc->Width == 0 || desc->Height == 0) return (int32_t)0x80070057u;
    @autoreleasepool {
        id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
        MTLPixelFormat pf = dxgi_to_mtl(desc->Format);
        int is_depth = (pf == MTLPixelFormatDepth32Float || pf == MTLPixelFormatDepth32Float_Stencil8 || (desc->BindFlags & 0x40u));
        if (is_depth && pf != MTLPixelFormatDepth32Float && pf != MTLPixelFormatDepth32Float_Stencil8) {
            pf = MTLPixelFormatDepth32Float;
        }
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf
                                                                                      width:desc->Width
                                                                                     height:desc->Height
                                                                                  mipmapped:(desc->MipLevels != 1 && desc->Width >= 4 && desc->Height >= 4)];
        if ((desc->MiscFlags & 0x4u) && desc->ArraySize >= 6 && desc->Width == desc->Height) {
            td.textureType = (desc->ArraySize > 6) ? MTLTextureTypeCubeArray : MTLTextureTypeCube;
            td.arrayLength = (desc->ArraySize > 6) ? (desc->ArraySize / 6) : 1;
        } else if (desc->ArraySize > 1) {
            td.textureType = MTLTextureType2DArray;
            td.arrayLength = desc->ArraySize;
        }
        if (desc->MipLevels > 0 && desc->MipLevels < td.mipmapLevelCount) {
            td.mipmapLevelCount = desc->MipLevels;
        }
        td.storageMode = is_depth ? MTLStorageModePrivate : MTLStorageModeShared;
        MTLTextureUsage usage = MTLTextureUsageShaderRead;
        if (is_depth) usage |= MTLTextureUsageRenderTarget;
        if (desc->BindFlags & 0x20u) usage |= MTLTextureUsageRenderTarget;
        if (desc->BindFlags & 0x80u) usage |= MTLTextureUsageShaderWrite;
        td.usage = usage;
        id<MTLTexture> mt = [mdev newTextureWithDescriptor:td];
        if (!mt) {
            td.pixelFormat = is_depth ? MTLPixelFormatDepth32Float : MTLPixelFormatRGBA8Unorm;
            td.mipmapLevelCount = 1;
            mt = [mdev newTextureWithDescriptor:td];
        }
        if (!mt) return (int32_t)0x8007000Eu;
        if (!is_depth && init && init->pSysMem && td.textureType == MTLTextureType2D) {
            uint32_t pitch = init->SysMemPitch ? init->SysMemPitch : desc->Width * dxgi_bpp(desc->Format);
            [mt replaceRegion:MTLRegionMake2D(0, 0, desc->Width, desc->Height)
                  mipmapLevel:0
                    withBytes:init->pSysMem
                  bytesPerRow:pitch];
        }
        F4MetalTexture2DObj *t = (F4MetalTexture2DObj *)f4_rust_calloc(1, sizeof(F4MetalTexture2DObj));
        t->base.vtbl = g_res_vtbl;
        t->base.ref_count = 1;
        t->base.kind = F4_COM_TEXTURE2D;
        t->base.destroy_fn = destroy_tex2d;
        t->mtl_texture = (__bridge_retained void *)mt;
        t->width = desc->Width;
        t->height = desc->Height;
        t->mip_levels = desc->MipLevels ? desc->MipLevels : 1;
        t->array_size = desc->ArraySize ? desc->ArraySize : 1;
        t->dxgi_format = desc->Format;
        t->mtl_format = td.pixelFormat;
        t->bind_flags = desc->BindFlags;
        *out_tex = t;
        return 0;
    }
}

static int32_t dev_create_tex3d(void *self, const F4D3D11Texture3DDesc *desc, const F4D3D11SubresourceData *init, void **out_tex) {
    F4MetalDeviceObj *dev = (F4MetalDeviceObj *)self;
    if (!dev || !desc || !out_tex || desc->Width == 0 || desc->Height == 0 || desc->Depth == 0) return (int32_t)0x80070057u;
    @autoreleasepool {
        id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
        MTLPixelFormat pf = dxgi_to_mtl(desc->Format);
        MTLTextureDescriptor *td = [[MTLTextureDescriptor alloc] init];
        td.textureType = MTLTextureType3D;
        td.pixelFormat = pf;
        td.width = desc->Width;
        td.height = desc->Height;
        td.depth = desc->Depth;
        td.mipmapLevelCount = 1;
        td.storageMode = MTLStorageModeShared;
        td.usage = MTLTextureUsageShaderRead | ((desc->BindFlags & 0x20u) ? MTLTextureUsageRenderTarget : 0) | ((desc->BindFlags & 0x80u) ? MTLTextureUsageShaderWrite : 0);
        id<MTLTexture> mt = [mdev newTextureWithDescriptor:td];
        if (!mt) {
            td.pixelFormat = MTLPixelFormatRGBA8Unorm;
            mt = [mdev newTextureWithDescriptor:td];
        }
        if (!mt) return (int32_t)0x8007000Eu;
        if (init && init->pSysMem) {
            uint32_t row_pitch = init->SysMemPitch ? init->SysMemPitch : desc->Width * dxgi_bpp(desc->Format);
            uint32_t slice_pitch = init->SysMemSlicePitch ? init->SysMemSlicePitch : row_pitch * desc->Height;
            [mt replaceRegion:MTLRegionMake3D(0, 0, 0, desc->Width, desc->Height, desc->Depth)
                  mipmapLevel:0
                        slice:0
                    withBytes:init->pSysMem
                  bytesPerRow:row_pitch
                bytesPerImage:slice_pitch];
        }
        F4MetalTexture2DObj *t = (F4MetalTexture2DObj *)f4_rust_calloc(1, sizeof(F4MetalTexture2DObj));
        t->base.vtbl = g_res_vtbl;
        t->base.ref_count = 1;
        t->base.kind = F4_COM_TEXTURE2D;
        t->base.destroy_fn = destroy_tex2d;
        t->mtl_texture = (__bridge_retained void *)mt;
        t->width = desc->Width;
        t->height = desc->Height;
        t->mip_levels = desc->MipLevels ? desc->MipLevels : 1;
        t->array_size = desc->Depth;
        t->dxgi_format = desc->Format;
        t->mtl_format = td.pixelFormat;
        t->bind_flags = desc->BindFlags;
        *out_tex = t;
        return 0;
    }
}

static int32_t dev_create_query(void *self, const void *desc, void **out_query) {
    (void)self; (void)desc;
    if (!out_query) return (int32_t)0x80070057u;
    F4ComObj *q = (F4ComObj *)f4_rust_calloc(1, sizeof(F4ComObj));
    q->vtbl = g_res_vtbl;
    q->ref_count = 1;
    q->kind = F4_COM_GENERIC;
    *out_query = q;
    return 0;
}

static int32_t ctx_get_data(void *self, void *async_obj, void *data, uint32_t data_size, uint32_t flags) {
    (void)self; (void)async_obj; (void)flags;
    if (data && data_size > 0) {
        memset(data, 0, data_size);
        if (data_size == 4) *(uint32_t *)data = 1u;
        else if (data_size == 8) *(uint64_t *)data = 1ULL;
    }
    return 0; /* S_OK: query finished immediately */
}

static int32_t create_view_internal(void *res_raw, uint32_t view_kind, void **out_view) {
    if (!res_raw || !out_view) return (int32_t)0x80070057u;
    F4MetalViewObj *v = (F4MetalViewObj *)f4_rust_calloc(1, sizeof(F4MetalViewObj));
    v->base.vtbl = g_res_vtbl;
    v->base.ref_count = 1;
    v->base.kind = F4_COM_VIEW;
    v->base.destroy_fn = destroy_view;
    v->resource = (F4ComObj *)res_raw;
    v->view_kind = view_kind;
    com_addref(res_raw);
    *out_view = v;
    return 0;
}

static int32_t dev_create_srv(void *self, void *res, const void *desc, void **out_srv) {
    (void)self; (void)desc; return create_view_internal(res, 1, out_srv);
}
static int32_t dev_create_uav(void *self, void *res, const void *desc, void **out_uav) {
    (void)self; (void)desc; return create_view_internal(res, 4, out_uav);
}
static int32_t dev_create_rtv(void *self, void *res, const void *desc, void **out_rtv) {
    (void)self; (void)desc; return create_view_internal(res, 2, out_rtv);
}
static int32_t dev_create_dsv(void *self, void *res, const void *desc, void **out_dsv) {
    (void)self; (void)desc; return create_view_internal(res, 3, out_dsv);
}

static int32_t dev_create_input_layout(
    void *self, const F4D3D11InputElementDesc *descs, uint32_t num, const void *bc, size_t bc_len, void **out_il
) {
    (void)self; (void)bc; (void)bc_len;
    if (!descs || num == 0 || !out_il) return (int32_t)0x80070057u;
    F4MetalInputLayoutObj *il = (F4MetalInputLayoutObj *)f4_rust_calloc(1, sizeof(F4MetalInputLayoutObj));
    il->base.vtbl = g_res_vtbl;
    il->base.ref_count = 1;
    il->base.kind = F4_COM_INPUT_LAYOUT;
    il->count = num < 16 ? num : 16;
    for (uint32_t i = 0; i < il->count; ++i) il->elems[i] = descs[i];
    *out_il = il;
    return 0;
}

static int32_t mtl_create_shader_internal(
    F4MetalDeviceObj *dev, const uint8_t *bytecode, size_t len, const char *entry_name, void **pp_shader
) {
    if (!dev || !bytecode || len < 32 || !pp_shader) return (int32_t)0x80070057u;
    if (memcmp(bytecode, "DXBC", 4) != 0) return (int32_t)0x80004005u;
    F4MetalShaderObj *sh = (F4MetalShaderObj *)f4_rust_calloc(1, sizeof(F4MetalShaderObj));
    if (!sh) return (int32_t)0x8007000Eu;
    sh->dxbc_copy = (uint8_t *)malloc(len);
    if (!sh->dxbc_copy) { f4_rust_free(sh); return (int32_t)0x8007000Eu; }
    memcpy(sh->dxbc_copy, bytecode, len);
    sh->dxbc_len = len;
    snprintf(sh->entry_name, sizeof(sh->entry_name), "%s", entry_name ? entry_name : "f4_vs_main");
    sh->base.vtbl = g_res_vtbl;
    sh->base.ref_count = 1;
    sh->base.kind = F4_COM_SHADER;
    sh->base.destroy_fn = destroy_shader;
    dev->shader_count++;
    *pp_shader = sh;
    return 0;
}

static int32_t dev_create_vs(void *self, const void *bc, size_t len, void *cls, void **out_vs) {
    (void)cls; return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_vs_main", out_vs);
}
static int32_t dev_create_gs(void *self, const void *bc, size_t len, void *cls, void **out_gs) {
    (void)cls; return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_gs_main", out_gs);
}
static int32_t dev_create_ps(void *self, const void *bc, size_t len, void *cls, void **out_ps) {
    (void)cls; return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_ps_main", out_ps);
}
static int32_t dev_create_hs(void *self, const void *bc, size_t len, void *cls, void **out_hs) {
    (void)cls; return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_hs_main", out_hs);
}
static int32_t dev_create_ds(void *self, const void *bc, size_t len, void *cls, void **out_ds) {
    (void)cls; return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_ds_main", out_ds);
}
static int32_t dev_create_cs(void *self, const void *bc, size_t len, void *cls, void **out_cs) {
    (void)cls; return mtl_create_shader_internal((F4MetalDeviceObj *)self, (const uint8_t *)bc, len, "f4_cs_main", out_cs);
}

static int32_t dev_create_blend(void *self, const F4D3D11BlendDesc *desc, void **out_bs) {
    (void)self;
    if (!out_bs) return (int32_t)0x80070057u;
    F4MetalBlendObj *bs = (F4MetalBlendObj *)f4_rust_calloc(1, sizeof(F4MetalBlendObj));
    bs->base.vtbl = g_res_vtbl;
    bs->base.ref_count = 1;
    bs->base.kind = F4_COM_BLEND;
    if (desc) {
        bs->blend_enable = desc->RenderTarget[0].BlendEnable != 0;
        bs->src_blend = desc->RenderTarget[0].SrcBlend;
        bs->dst_blend = desc->RenderTarget[0].DestBlend;
        bs->blend_op = desc->RenderTarget[0].BlendOp;
    }
    *out_bs = bs;
    return 0;
}

static int32_t dev_create_dss(void *self, const F4D3D11DepthStencilDesc *desc, void **out_dss) {
    F4MetalDeviceObj *dev = (F4MetalDeviceObj *)self;
    if (!dev || !out_dss) return (int32_t)0x80070057u;
    @autoreleasepool {
        id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
        MTLDepthStencilDescriptor *d = [[MTLDepthStencilDescriptor alloc] init];
        d.depthWriteEnabled = (!desc || desc->DepthWriteMask != 0) ? YES : NO;
        d.depthCompareFunction = (!desc || desc->DepthEnable) ? MTLCompareFunctionLessEqual : MTLCompareFunctionAlways;
        id<MTLDepthStencilState> dss = [mdev newDepthStencilStateWithDescriptor:d];
        F4MetalDepthStencilObj *obj = (F4MetalDepthStencilObj *)f4_rust_calloc(1, sizeof(F4MetalDepthStencilObj));
        obj->base.vtbl = g_res_vtbl;
        obj->base.ref_count = 1;
        obj->base.kind = F4_COM_DEPTH_STENCIL;
        obj->base.destroy_fn = destroy_dss;
        obj->mtl_dss = dss ? (__bridge_retained void *)dss : NULL;
        *out_dss = obj;
        return 0;
    }
}

static int32_t dev_create_rast(void *self, const F4D3D11RasterizerDesc *desc, void **out_rs) {
    (void)self;
    if (!out_rs) return (int32_t)0x80070057u;
    F4MetalRasterizerObj *rs = (F4MetalRasterizerObj *)f4_rust_calloc(1, sizeof(F4MetalRasterizerObj));
    rs->base.vtbl = g_res_vtbl;
    rs->base.ref_count = 1;
    rs->base.kind = F4_COM_RASTERIZER;
    rs->cull_mode = MTLCullModeNone;
    rs->fill_mode = MTLTriangleFillModeFill;
    if (desc) {
        if (desc->CullMode == 2) rs->cull_mode = MTLCullModeFront;
        else if (desc->CullMode == 3) rs->cull_mode = MTLCullModeBack;
        if (desc->FillMode == 2) rs->fill_mode = MTLTriangleFillModeLines;
        rs->scissor_enable = desc->ScissorEnable != 0;
    }
    *out_rs = rs;
    return 0;
}

static int32_t dev_create_sampler(void *self, const F4D3D11SamplerDesc *desc, void **out_samp) {
    F4MetalDeviceObj *dev = (F4MetalDeviceObj *)self;
    if (!dev || !out_samp) return (int32_t)0x80070057u;
    @autoreleasepool {
        id<MTLDevice> mdev = (__bridge id<MTLDevice>)dev->mtl_device;
        MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
        sd.minFilter = MTLSamplerMinMagFilterLinear;
        sd.magFilter = MTLSamplerMinMagFilterLinear;
        sd.mipFilter = MTLSamplerMipFilterLinear;
        sd.sAddressMode = MTLSamplerAddressModeRepeat;
        sd.tAddressMode = MTLSamplerAddressModeRepeat;
        if (desc) {
            if (desc->AddressU == 3) sd.sAddressMode = MTLSamplerAddressModeClampToEdge;
            if (desc->AddressV == 3) sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
            if (desc->Filter == 0) {
                sd.minFilter = MTLSamplerMinMagFilterNearest;
                sd.magFilter = MTLSamplerMinMagFilterNearest;
            }
            sd.maxAnisotropy = desc->MaxAnisotropy > 0 ? MIN(desc->MaxAnisotropy, 16u) : 1;
        }
        id<MTLSamplerState> ms = [mdev newSamplerStateWithDescriptor:sd];
        F4MetalSamplerObj *s = (F4MetalSamplerObj *)f4_rust_calloc(1, sizeof(F4MetalSamplerObj));
        s->base.vtbl = g_res_vtbl;
        s->base.ref_count = 1;
        s->base.kind = F4_COM_SAMPLER;
        s->base.destroy_fn = destroy_sampler;
        s->mtl_sampler = ms ? (__bridge_retained void *)ms : NULL;
        *out_samp = s;
        return 0;
    }
}

static int32_t dev_create_deferred_ctx(void *self, uint32_t flags, void **out_ctx) {
    (void)flags;
    F4MetalDeviceObj *dev = (F4MetalDeviceObj *)self;
    if (!dev || !out_ctx) return (int32_t)0x80070057u;
    F4MetalContextObj *ctx = (F4MetalContextObj *)f4_rust_calloc(1, sizeof(F4MetalContextObj));
    ctx->base.vtbl = g_ctx_vtbl;
    ctx->base.ref_count = 1;
    ctx->base.kind = F4_COM_CONTEXT;
    ctx->base.destroy_fn = destroy_context;
    ctx->dev = dev;
    ctx->is_deferred = 1;
    ctx->topology = 4;
    *out_ctx = ctx;
    return 0;
}

/* ---- ID3D11DeviceContext methods (Immediate + Deferred Execution) ---- */
static void ctx_vs_set_cb(void *self, uint32_t start, uint32_t num, void *const *bufs) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !bufs) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_CB; c.a = 1; c.b = start; c.c = num < F4_MAX_BIND ? num : F4_MAX_BIND;
        for (uint32_t i = 0; i < c.c; ++i) c.ptrs[i] = bufs[i];
        record_cmd(ctx, &c); return;
    }
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->vs_cbs[start + i] = (F4MetalBufferObj *)bufs[i];
}

static void ctx_ps_set_cb(void *self, uint32_t start, uint32_t num, void *const *bufs) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !bufs) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_CB; c.a = 0; c.b = start; c.c = num < F4_MAX_BIND ? num : F4_MAX_BIND;
        for (uint32_t i = 0; i < c.c; ++i) c.ptrs[i] = bufs[i];
        record_cmd(ctx, &c); return;
    }
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->ps_cbs[start + i] = (F4MetalBufferObj *)bufs[i];
}

static void ctx_cs_set_cb(void *self, uint32_t start, uint32_t num, void *const *bufs) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !bufs) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_CB; c.a = 5; c.b = start; c.c = num < F4_MAX_BIND ? num : F4_MAX_BIND;
        for (uint32_t i = 0; i < c.c; ++i) c.ptrs[i] = bufs[i];
        record_cmd(ctx, &c); return;
    }
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->cs_cbs[start + i] = (F4MetalBufferObj *)bufs[i];
}

static void ctx_ps_set_srv(void *self, uint32_t start, uint32_t num, void *const *srvs) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !srvs) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_SRV; c.a = 0; c.b = start; c.c = num < F4_MAX_BIND ? num : F4_MAX_BIND;
        for (uint32_t i = 0; i < c.c; ++i) c.ptrs[i] = srvs[i];
        record_cmd(ctx, &c); return;
    }
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->ps_srvs[start + i] = (F4MetalViewObj *)srvs[i];
}

static void ctx_vs_set_srv(void *self, uint32_t start, uint32_t num, void *const *srvs) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !srvs) return;
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->vs_srvs[start + i] = (F4MetalViewObj *)srvs[i];
}

static void ctx_cs_set_srv(void *self, uint32_t start, uint32_t num, void *const *srvs) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !srvs) return;
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->cs_srvs[start + i] = (F4MetalViewObj *)srvs[i];
}

static void ctx_ps_set_samplers(void *self, uint32_t start, uint32_t num, void *const *samps) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !samps) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_SAMPLER; c.a = 0; c.b = start; c.c = num < F4_MAX_BIND ? num : F4_MAX_BIND;
        for (uint32_t i = 0; i < c.c; ++i) c.ptrs[i] = samps[i];
        record_cmd(ctx, &c); return;
    }
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->ps_samps[start + i] = (F4MetalSamplerObj *)samps[i];
}

static void ctx_vs_set_samplers(void *self, uint32_t start, uint32_t num, void *const *samps) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !samps) return;
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->vs_samps[start + i] = (F4MetalSamplerObj *)samps[i];
}

static void ctx_cs_set_samplers(void *self, uint32_t start, uint32_t num, void *const *samps) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !samps) return;
    for (uint32_t i = 0; i < num && start + i < F4_MAX_BIND; ++i) ctx->cs_samps[start + i] = (F4MetalSamplerObj *)samps[i];
}

static void ctx_cs_set_uavs(void *self, uint32_t start, uint32_t num, void *const *uavs, const uint32_t *counts) {
    (void)counts;
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !uavs) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_UAV; c.a = start; c.b = num < 2 ? num : 2;
        for (uint32_t i = 0; i < c.b; ++i) c.ptrs[i] = uavs[i];
        record_cmd(ctx, &c); return;
    }
    for (uint32_t i = 0; i < num && start + i < 2; ++i) ctx->cs_uavs[start + i] = (F4MetalViewObj *)uavs[i];
}

static void ctx_vs_set_shader(void *self, void *sh, void *const *ci, uint32_t n) {
    (void)ci; (void)n;
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_VS; c.ptrs[0] = sh; record_cmd(ctx, &c); return; }
    ctx->vs = (F4MetalShaderObj *)sh;
}

static void ctx_ps_set_shader(void *self, void *sh, void *const *ci, uint32_t n) {
    (void)ci; (void)n;
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_PS; c.ptrs[0] = sh; record_cmd(ctx, &c); return; }
    ctx->ps = (F4MetalShaderObj *)sh;
}

static void ctx_cs_set_shader(void *self, void *sh, void *const *ci, uint32_t n) {
    (void)ci; (void)n;
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_CS; c.ptrs[0] = sh; record_cmd(ctx, &c); return; }
    ctx->cs = (F4MetalShaderObj *)sh;
}

static void ctx_ia_set_il(void *self, void *il) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_IL; c.ptrs[0] = il; record_cmd(ctx, &c); return; }
    ctx->il = (F4MetalInputLayoutObj *)il;
}

static void ctx_ia_set_vb(void *self, uint32_t start, uint32_t num, void *const *vbs, const uint32_t *strides, const uint32_t *offsets) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !vbs) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_VB; c.a = start; c.b = num < F4_MAX_VB ? num : F4_MAX_VB;
        c.c = strides ? strides[0] : 0; c.d = offsets ? offsets[0] : 0;
        for (uint32_t i = 0; i < c.b; ++i) c.ptrs[i] = vbs[i];
        record_cmd(ctx, &c); return;
    }
    for (uint32_t i = 0; i < num && start + i < F4_MAX_VB; ++i) {
        ctx->vbs[start + i] = (F4MetalBufferObj *)vbs[i];
        ctx->vb_strides[start + i] = strides ? strides[i] : 0;
        ctx->vb_offsets[start + i] = offsets ? offsets[i] : 0;
    }
}

static void ctx_ia_set_ib(void *self, void *ib, uint32_t fmt, uint32_t off) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_IB; c.a = fmt; c.b = off; c.ptrs[0] = ib; record_cmd(ctx, &c); return; }
    ctx->ib = (F4MetalBufferObj *)ib;
    ctx->ib_format = fmt;
    ctx->ib_offset = off;
}

static void ctx_ia_set_topo(void *self, uint32_t topo) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_TOPO; c.a = topo; record_cmd(ctx, &c); return; }
    ctx->topology = topo;
}

static void ctx_om_set_rtv(void *self, uint32_t num, void *const *rtvs, void *dsv) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_RTV; c.a = num < F4_MAX_RTV ? num : F4_MAX_RTV;
        for (uint32_t i = 0; i < c.a && rtvs; ++i) c.ptrs[i] = rtvs[i];
        c.ptrs[7] = dsv;
        record_cmd(ctx, &c); return;
    }
    ctx->rtv_count = num < F4_MAX_RTV ? num : F4_MAX_RTV;
    for (uint32_t i = 0; i < F4_MAX_RTV; ++i) {
        ctx->rtvs[i] = (rtvs && i < ctx->rtv_count) ? (F4MetalViewObj *)rtvs[i] : NULL;
    }
    ctx->dsv = (F4MetalViewObj *)dsv;
}

static void ctx_om_set_blend(void *self, void *bs, const float factor[4], uint32_t mask) {
    (void)factor; (void)mask;
    ((F4MetalContextObj *)self)->blend = (F4MetalBlendObj *)bs;
}

static void ctx_om_set_dss(void *self, void *dss, uint32_t stencil_ref) {
    (void)stencil_ref;
    ((F4MetalContextObj *)self)->dss = (F4MetalDepthStencilObj *)dss;
}

static void ctx_rs_set_state(void *self, void *rs) {
    ((F4MetalContextObj *)self)->rast = (F4MetalRasterizerObj *)rs;
}

static void ctx_rs_set_viewports(void *self, uint32_t num, const F4D3D11Viewport *vps) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || num == 0 || !vps) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_SET_VP;
        c.f[0] = vps[0].TopLeftX; c.f[1] = vps[0].TopLeftY; c.f[2] = vps[0].Width; c.f[3] = vps[0].Height;
        record_cmd(ctx, &c); return;
    }
    ctx->viewport = vps[0];
    ctx->has_viewport = 1;
}

static void ctx_rs_set_scissors(void *self, uint32_t num, const F4D3D11Rect *rects) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || num == 0 || !rects) return;
    ctx->scissor = rects[0];
    ctx->has_scissor = 1;
}

static int32_t ctx_map(void *self, void *res_raw, uint32_t sub, uint32_t map_type, uint32_t flags, F4D3D11MappedSubresource *mapped) {
    (void)self; (void)sub; (void)map_type; (void)flags;
    if (!res_raw || !mapped) return (int32_t)0x80070057u;
    F4ComObj *obj = (F4ComObj *)res_raw;
    if (obj->kind == F4_COM_BUFFER) {
        F4MetalBufferObj *b = (F4MetalBufferObj *)obj;
        id<MTLBuffer> mb = (__bridge id<MTLBuffer>)b->mtl_buffer;
        mapped->pData = mb.contents;
        mapped->RowPitch = b->byte_width;
        mapped->DepthPitch = b->byte_width;
        return 0;
    }
    return (int32_t)0x80004001u;
}

static void ctx_unmap(void *self, void *res_raw, uint32_t sub) {
    (void)self; (void)res_raw; (void)sub;
    /* Apple Silicon Unified Memory (MTLResourceStorageModeShared) is coherent without flushes */
}

static void ctx_update_subresource(
    void *self, void *dst_raw, uint32_t dst_sub, const void *box, const void *src, uint32_t row_pitch, uint32_t depth_pitch
) {
    (void)self; (void)dst_sub; (void)box; (void)depth_pitch;
    if (!dst_raw || !src) return;
    F4ComObj *obj = (F4ComObj *)dst_raw;
    @autoreleasepool {
        if (obj->kind == F4_COM_BUFFER) {
            F4MetalBufferObj *b = (F4MetalBufferObj *)obj;
            id<MTLBuffer> mb = (__bridge id<MTLBuffer>)b->mtl_buffer;
            memcpy(mb.contents, src, b->byte_width);
        } else if (obj->kind == F4_COM_TEXTURE2D) {
            F4MetalTexture2DObj *t = (F4MetalTexture2DObj *)obj;
            id<MTLTexture> mt = (__bridge id<MTLTexture>)t->mtl_texture;
            uint32_t pitch = row_pitch ? row_pitch : t->width * dxgi_bpp(t->dxgi_format);
            [mt replaceRegion:MTLRegionMake2D(0, 0, t->width, t->height) mipmapLevel:0 withBytes:src bytesPerRow:pitch];
        }
    }
}

static void ctx_copy_resource(void *self, void *dst_raw, void *src_raw) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !dst_raw || !src_raw) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_COPY_RESOURCE; c.ptrs[0] = dst_raw; c.ptrs[1] = src_raw;
        record_cmd(ctx, &c); return;
    }
    F4ComObj *d = (F4ComObj *)dst_raw, *s = (F4ComObj *)src_raw;
    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)ctx->dev->mtl_queue;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
        if (d->kind == F4_COM_BUFFER && s->kind == F4_COM_BUFFER) {
            F4MetalBufferObj *db = (F4MetalBufferObj *)d, *sb = (F4MetalBufferObj *)s;
            NSUInteger n = db->byte_width < sb->byte_width ? db->byte_width : sb->byte_width;
            [bl copyFromBuffer:(__bridge id<MTLBuffer>)sb->mtl_buffer sourceOffset:0
                      toBuffer:(__bridge id<MTLBuffer>)db->mtl_buffer destinationOffset:0 size:n];
        } else if (d->kind == F4_COM_TEXTURE2D && s->kind == F4_COM_TEXTURE2D) {
            F4MetalTexture2DObj *dt = (F4MetalTexture2DObj *)d, *st = (F4MetalTexture2DObj *)s;
            [bl copyFromTexture:(__bridge id<MTLTexture>)st->mtl_texture
                      toTexture:(__bridge id<MTLTexture>)dt->mtl_texture];
        }
        [bl endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
    }
}

static void ctx_clear_rtv(void *self, void *rtv_raw, const float color[4]) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !rtv_raw || !color) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_CLEAR_RTV;
        c.ptrs[0] = rtv_raw; memcpy(c.f, color, 16);
        record_cmd(ctx, &c); return;
    }
    F4MetalViewObj *v = (F4MetalViewObj *)rtv_raw;
    if (!v->resource || v->resource->kind != F4_COM_TEXTURE2D) return;
    @autoreleasepool {
        id<MTLTexture> mt = (__bridge id<MTLTexture>)((F4MetalTexture2DObj *)v->resource)->mtl_texture;
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)ctx->dev->mtl_queue;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = mt;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(color[0], color[1], color[2], color[3]);
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
    }
}

static void ctx_clear_dsv(void *self, void *dsv_raw, uint32_t flags, float depth, uint8_t stencil) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !dsv_raw) return;
    if (ctx->is_deferred) {
        F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_CLEAR_DSV;
        c.a = flags; c.b = stencil; c.f[0] = depth; c.ptrs[0] = dsv_raw;
        record_cmd(ctx, &c); return;
    }
    F4MetalViewObj *v = (F4MetalViewObj *)dsv_raw;
    if (!v->resource || v->resource->kind != F4_COM_TEXTURE2D) return;
    @autoreleasepool {
        F4MetalTexture2DObj *dt = (F4MetalTexture2DObj *)v->resource;
        id<MTLTexture> mt = (__bridge id<MTLTexture>)dt->mtl_texture;
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)ctx->dev->mtl_queue;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.depthAttachment.texture = mt;
        rpd.depthAttachment.loadAction = MTLLoadActionClear;
        rpd.depthAttachment.storeAction = MTLStoreActionStore;
        rpd.depthAttachment.clearDepth = depth;
        if (dt->mtl_format == MTLPixelFormatDepth32Float_Stencil8) {
            rpd.stencilAttachment.texture = mt;
            rpd.stencilAttachment.loadAction = MTLLoadActionClear;
            rpd.stencilAttachment.storeAction = MTLStoreActionStore;
            rpd.stencilAttachment.clearStencil = stencil;
        }
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
    }
}

static void execute_metal_draw(
    F4MetalContextObj *ctx, int indexed, uint32_t count, uint32_t instance_count, uint32_t start_loc, int32_t base_vtx
) {
    if (!ctx || !ctx->dev || count == 0 || ctx->rtv_count == 0) return;
    @autoreleasepool {
        id<MTLRenderPipelineState> pso = get_or_build_pso(ctx);
        if (!pso) return;

        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        uint32_t rt_w = 0, rt_h = 0;
        for (uint32_t i = 0; i < ctx->rtv_count && i < F4_MAX_RTV; ++i) {
            if (!ctx->rtvs[i] || !ctx->rtvs[i]->resource || ctx->rtvs[i]->resource->kind != F4_COM_TEXTURE2D) continue;
            F4MetalTexture2DObj *t = (F4MetalTexture2DObj *)ctx->rtvs[i]->resource;
            rpd.colorAttachments[i].texture = (__bridge id<MTLTexture>)t->mtl_texture;
            rpd.colorAttachments[i].loadAction = MTLLoadActionLoad;
            rpd.colorAttachments[i].storeAction = MTLStoreActionStore;
            if (rt_w == 0) { rt_w = t->width; rt_h = t->height; }
        }
        if (rt_w == 0) return;

        if (ctx->dsv && ctx->dsv->resource && ctx->dsv->resource->kind == F4_COM_TEXTURE2D) {
            F4MetalTexture2DObj *dt = (F4MetalTexture2DObj *)ctx->dsv->resource;
            rpd.depthAttachment.texture = (__bridge id<MTLTexture>)dt->mtl_texture;
            rpd.depthAttachment.loadAction = MTLLoadActionLoad;
            rpd.depthAttachment.storeAction = MTLStoreActionStore;
        }

        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)ctx->dev->mtl_queue;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        [enc setRenderPipelineState:pso];

        if (ctx->dss && ctx->dss->mtl_dss) {
            [enc setDepthStencilState:(__bridge id<MTLDepthStencilState>)ctx->dss->mtl_dss];
        }
        if (ctx->rast) {
            [enc setCullMode:ctx->rast->cull_mode];
            [enc setTriangleFillMode:ctx->rast->fill_mode];
        }
        MTLViewport vp;
        if (ctx->has_viewport && ctx->viewport.Width > 0 && ctx->viewport.Height > 0) {
            vp = (MTLViewport){ ctx->viewport.TopLeftX, ctx->viewport.TopLeftY,
                                ctx->viewport.Width, ctx->viewport.Height,
                                ctx->viewport.MinDepth, ctx->viewport.MaxDepth };
        } else {
            vp = (MTLViewport){ 0.0, 0.0, (double)rt_w, (double)rt_h, 0.0, 1.0 };
        }
        [enc setViewport:vp];

        /* Bind vertex buffers (slots 0..7) */
        id<MTLBuffer> dummyBuf = (__bridge id<MTLBuffer>)ctx->dev->dummy_cbuf;
        id<MTLTexture> dummyTex = (__bridge id<MTLTexture>)ctx->dev->dummy_tex;
        id<MTLSamplerState> dummySamp = (__bridge id<MTLSamplerState>)ctx->dev->dummy_sampler;

        for (uint32_t i = 0; i < F4_MAX_VB; ++i) {
            if (ctx->vbs[i] && ctx->vbs[i]->mtl_buffer) {
                [enc setVertexBuffer:(__bridge id<MTLBuffer>)ctx->vbs[i]->mtl_buffer
                              offset:ctx->vb_offsets[i]
                             atIndex:i];
            }
        }
        /* Bind VS/PS constant buffers, SRVs, and samplers (matching dxbc.rs slot layout) */
        for (uint32_t i = 0; i < F4_MAX_BIND; ++i) {
            id<MTLBuffer> vcb = (ctx->vs_cbs[i] && ctx->vs_cbs[i]->mtl_buffer)
                ? (__bridge id<MTLBuffer>)ctx->vs_cbs[i]->mtl_buffer : dummyBuf;
            id<MTLBuffer> pcb = (ctx->ps_cbs[i] && ctx->ps_cbs[i]->mtl_buffer)
                ? (__bridge id<MTLBuffer>)ctx->ps_cbs[i]->mtl_buffer : dummyBuf;
            [enc setVertexBuffer:vcb offset:0 atIndex:16 + i];
            [enc setFragmentBuffer:pcb offset:0 atIndex:i];

            id<MTLTexture> vt = (ctx->vs_srvs[i] && ctx->vs_srvs[i]->resource && ctx->vs_srvs[i]->resource->kind == F4_COM_TEXTURE2D)
                ? (__bridge id<MTLTexture>)((F4MetalTexture2DObj *)ctx->vs_srvs[i]->resource)->mtl_texture : dummyTex;
            id<MTLTexture> pt = (ctx->ps_srvs[i] && ctx->ps_srvs[i]->resource && ctx->ps_srvs[i]->resource->kind == F4_COM_TEXTURE2D)
                ? (__bridge id<MTLTexture>)((F4MetalTexture2DObj *)ctx->ps_srvs[i]->resource)->mtl_texture : dummyTex;
            [enc setVertexTexture:vt atIndex:i];
            [enc setFragmentTexture:pt atIndex:i];

            id<MTLSamplerState> vsa = (ctx->vs_samps[i] && ctx->vs_samps[i]->mtl_sampler)
                ? (__bridge id<MTLSamplerState>)ctx->vs_samps[i]->mtl_sampler : dummySamp;
            id<MTLSamplerState> psa = (ctx->ps_samps[i] && ctx->ps_samps[i]->mtl_sampler)
                ? (__bridge id<MTLSamplerState>)ctx->ps_samps[i]->mtl_sampler : dummySamp;
            [enc setVertexSamplerState:vsa atIndex:i];
            [enc setFragmentSamplerState:psa atIndex:i];
        }

        MTLPrimitiveType ptype = d3d_topo_to_mtl(ctx->topology);
        uint32_t inst = instance_count > 0 ? instance_count : 1;
        if (indexed && ctx->ib && ctx->ib->mtl_buffer) {
            MTLIndexType itype = (ctx->ib_format == 57) ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32;
            NSUInteger isz = (itype == MTLIndexTypeUInt16) ? 2 : 4;
            [enc drawIndexedPrimitives:ptype
                            indexCount:count
                             indexType:itype
                           indexBuffer:(__bridge id<MTLBuffer>)ctx->ib->mtl_buffer
                     indexBufferOffset:ctx->ib_offset + (NSUInteger)start_loc * isz
                         instanceCount:inst
                            baseVertex:base_vtx
                          baseInstance:0];
        } else {
            [enc drawPrimitives:ptype vertexStart:start_loc vertexCount:count instanceCount:inst];
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        ctx->dev->draw_calls++;
    }
}

static void ctx_draw(void *self, uint32_t vtx_cnt, uint32_t start_vtx) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_DRAW; c.a = vtx_cnt; c.b = start_vtx; record_cmd(ctx, &c); return; }
    execute_metal_draw(ctx, 0, vtx_cnt, 1, start_vtx, 0);
}

static void ctx_draw_indexed(void *self, uint32_t idx_cnt, uint32_t start_idx, int32_t base_vtx) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_DRAW_INDEXED; c.a = idx_cnt; c.b = start_idx; c.c = (uint32_t)base_vtx; record_cmd(ctx, &c); return; }
    execute_metal_draw(ctx, 1, idx_cnt, 1, start_idx, base_vtx);
}

static void ctx_draw_instanced(void *self, uint32_t vtx_per_inst, uint32_t inst_cnt, uint32_t start_vtx, uint32_t start_inst) {
    (void)start_inst;
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_DRAW_INSTANCED; c.a = vtx_per_inst; c.b = inst_cnt; c.c = start_vtx; record_cmd(ctx, &c); return; }
    execute_metal_draw(ctx, 0, vtx_per_inst, inst_cnt, start_vtx, 0);
}

static void ctx_draw_indexed_instanced(void *self, uint32_t idx_per_inst, uint32_t inst_cnt, uint32_t start_idx, int32_t base_vtx, uint32_t start_inst) {
    (void)start_inst;
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_DRAW_INDEXED_INSTANCED; c.a = idx_per_inst; c.b = inst_cnt; c.c = start_idx; c.d = (uint32_t)base_vtx; record_cmd(ctx, &c); return; }
    execute_metal_draw(ctx, 1, idx_per_inst, inst_cnt, start_idx, base_vtx);
}

static void ctx_dispatch(void *self, uint32_t gx, uint32_t gy, uint32_t gz) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !ctx->dev || gx == 0 || gy == 0 || gz == 0) return;
    if (ctx->is_deferred) { F4DeferredCmd c; memset(&c, 0, sizeof(c)); c.op = F4_CMD_DISPATCH; c.a = gx; c.b = gy; c.c = gz; record_cmd(ctx, &c); return; }
    @autoreleasepool {
        id<MTLComputePipelineState> cso = get_or_build_cso(ctx);
        if (!cso) return;
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)ctx->dev->mtl_queue;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:cso];

        id<MTLBuffer> dummyBuf = (__bridge id<MTLBuffer>)ctx->dev->dummy_cbuf;
        id<MTLTexture> dummyTex = (__bridge id<MTLTexture>)ctx->dev->dummy_tex;
        id<MTLSamplerState> dummySamp = (__bridge id<MTLSamplerState>)ctx->dev->dummy_sampler;
        for (uint32_t i = 0; i < F4_MAX_BIND; ++i) {
            id<MTLBuffer> cbuf = (ctx->cs_cbs[i] && ctx->cs_cbs[i]->mtl_buffer)
                ? (__bridge id<MTLBuffer>)ctx->cs_cbs[i]->mtl_buffer : dummyBuf;
            [enc setBuffer:cbuf offset:0 atIndex:i];
            id<MTLTexture> tx = (ctx->cs_srvs[i] && ctx->cs_srvs[i]->resource && ctx->cs_srvs[i]->resource->kind == F4_COM_TEXTURE2D)
                ? (__bridge id<MTLTexture>)((F4MetalTexture2DObj *)ctx->cs_srvs[i]->resource)->mtl_texture : dummyTex;
            [enc setTexture:tx atIndex:i];
            id<MTLSamplerState> sa = (ctx->cs_samps[i] && ctx->cs_samps[i]->mtl_sampler)
                ? (__bridge id<MTLSamplerState>)ctx->cs_samps[i]->mtl_sampler : dummySamp;
            [enc setSamplerState:sa atIndex:i];
        }
        for (uint32_t i = 0; i < 2; ++i) {
            id<MTLBuffer> ub = (ctx->cs_uavs[i] && ctx->cs_uavs[i]->resource && ctx->cs_uavs[i]->resource->kind == F4_COM_BUFFER)
                ? (__bridge id<MTLBuffer>)((F4MetalBufferObj *)ctx->cs_uavs[i]->resource)->mtl_buffer : dummyBuf;
            [enc setBuffer:ub offset:0 atIndex:4 + i];
        }

        MTLSize grid = MTLSizeMake(gx, gy, gz);
        MTLSize tg = MTLSizeMake(1, 1, 1);
        [enc dispatchThreads:grid threadsPerThreadgroup:tg];
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        ctx->dev->dispatch_calls++;
    }
}

static int32_t ctx_finish_cmdlist(void *self, int restore_state, void **out_cl) {
    (void)restore_state;
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!ctx || !ctx->is_deferred || !out_cl) return (int32_t)0x80070057u;
    F4MetalCommandListObj *cl = (F4MetalCommandListObj *)f4_rust_calloc(1, sizeof(F4MetalCommandListObj));
    cl->base.vtbl = g_res_vtbl;
    cl->base.ref_count = 1;
    cl->base.kind = F4_COM_CMDLIST;
    cl->base.destroy_fn = destroy_cmdlist;
    cl->cmds = ctx->rec_cmds;
    cl->count = ctx->rec_count;
    cl->cap = ctx->rec_cap;
    ctx->rec_cmds = NULL;
    ctx->rec_count = ctx->rec_cap = 0;
    *out_cl = cl;
    return 0;
}

static void ctx_execute_cmdlist(void *self, void *cl_raw, int restore_state) {
    (void)restore_state;
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    F4MetalCommandListObj *cl = (F4MetalCommandListObj *)cl_raw;
    if (!ctx || ctx->is_deferred || !cl) return;
    for (uint32_t i = 0; i < cl->count; ++i) {
        const F4DeferredCmd *c = &cl->cmds[i];
        switch (c->op) {
            case F4_CMD_CLEAR_RTV: ctx_clear_rtv(ctx, c->ptrs[0], c->f); break;
            case F4_CMD_CLEAR_DSV: ctx_clear_dsv(ctx, c->ptrs[0], c->a, c->f[0], (uint8_t)c->b); break;
            case F4_CMD_SET_RTV: ctx_om_set_rtv(ctx, c->a, c->ptrs, c->ptrs[7]); break;
            case F4_CMD_SET_VP: {
                F4D3D11Viewport vp = { c->f[0], c->f[1], c->f[2], c->f[3], 0.0f, 1.0f };
                ctx_rs_set_viewports(ctx, 1, &vp);
                break;
            }
            case F4_CMD_SET_VS: ctx_vs_set_shader(ctx, c->ptrs[0], NULL, 0); break;
            case F4_CMD_SET_PS: ctx_ps_set_shader(ctx, c->ptrs[0], NULL, 0); break;
            case F4_CMD_SET_CS: ctx_cs_set_shader(ctx, c->ptrs[0], NULL, 0); break;
            case F4_CMD_SET_IL: ctx_ia_set_il(ctx, c->ptrs[0]); break;
            case F4_CMD_SET_VB: {
                uint32_t st = c->c, of = c->d;
                ctx_ia_set_vb(ctx, c->a, c->b, c->ptrs, &st, &of);
                break;
            }
            case F4_CMD_SET_IB: ctx_ia_set_ib(ctx, c->ptrs[0], c->a, c->b); break;
            case F4_CMD_SET_TOPO: ctx_ia_set_topo(ctx, c->a); break;
            case F4_CMD_SET_CB:
                if (c->a == 1) ctx_vs_set_cb(ctx, c->b, c->c, c->ptrs);
                else if (c->a == 5) ctx_cs_set_cb(ctx, c->b, c->c, c->ptrs);
                else ctx_ps_set_cb(ctx, c->b, c->c, c->ptrs);
                break;
            case F4_CMD_SET_SRV: ctx_ps_set_srv(ctx, c->b, c->c, c->ptrs); break;
            case F4_CMD_SET_SAMPLER: ctx_ps_set_samplers(ctx, c->b, c->c, c->ptrs); break;
            case F4_CMD_SET_UAV: ctx_cs_set_uavs(ctx, c->a, c->b, c->ptrs, NULL); break;
            case F4_CMD_DRAW: ctx_draw(ctx, c->a, c->b); break;
            case F4_CMD_DRAW_INDEXED: ctx_draw_indexed(ctx, c->a, c->b, (int32_t)c->c); break;
            case F4_CMD_DRAW_INSTANCED: ctx_draw_instanced(ctx, c->a, c->b, c->c, 0); break;
            case F4_CMD_DRAW_INDEXED_INSTANCED: ctx_draw_indexed_instanced(ctx, c->a, c->b, c->c, (int32_t)c->d, 0); break;
            case F4_CMD_DISPATCH: ctx_dispatch(ctx, c->a, c->b, c->c); break;
            case F4_CMD_COPY_RESOURCE: ctx_copy_resource(ctx, c->ptrs[0], c->ptrs[1]); break;
        }
    }
    ctx->dev->deferred_replays++;
}

/* ---- MetalFX Spatial Scaler helper ---- */
static id<F4MTLFXSpatialScaler> create_metalfx_spatial_scaler(
    id<MTLDevice> dev,
    NSUInteger in_w, NSUInteger in_h, MTLPixelFormat in_fmt,
    NSUInteger out_w, NSUInteger out_h, MTLPixelFormat out_fmt
) {
    if (!f4_d3d11_metalfx_available()) return nil;
    Class descCls = NSClassFromString(@"MTLFXSpatialScalerDescriptor");
    if (!descCls) return nil;
    id descObj = [[descCls alloc] init];
    F4MTLFXSpatialScalerDescStub *d = (F4MTLFXSpatialScalerDescStub *)descObj;
    d.inputWidth = in_w;
    d.inputHeight = in_h;
    d.outputWidth = out_w;
    d.outputHeight = out_h;
    d.colorTextureFormat = in_fmt;
    d.outputTextureFormat = out_fmt;
    d.colorProcessingMode = 0; /* MTLFXSpatialScalerColorProcessingModePerceptual */
    return [d newSpatialScalerWithDevice:dev];
}

/* ---- IDXGISwapChain::Present & GetBuffer ---- */
static int32_t swapchain_present(void *self, uint32_t sync_interval, uint32_t flags) {
    (void)flags;
    F4MetalSwapChainObj *sc = (F4MetalSwapChainObj *)self;
    if (!sc || !sc->dev) return 0;

    F4FramePacer *pacer = f4_pacer_global();
    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    int use_mfx = (cfg && cfg->metalfx_upscale) ? 1 : 0;

    @autoreleasepool {
        CAMetalLayer *layer = g_metal_layer;
        if (layer) {
            layer.displaySyncEnabled = (sync_interval > 0 || pacer->plan.metal_display_sync) ? YES : NO;
            id<CAMetalDrawable> drawable = [layer nextDrawable];
            if (drawable) {
                id<MTLDevice> mdev = (__bridge id<MTLDevice>)sc->dev->mtl_device;
                id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)sc->dev->mtl_queue;
                id<MTLCommandBuffer> cb = [q commandBuffer];
                if (sc->backbuffer && sc->backbuffer->mtl_texture) {
                    id<MTLTexture> srcTex = (__bridge id<MTLTexture>)sc->backbuffer->mtl_texture;
                    id<MTLTexture> dstTex = drawable.texture;
                    if (srcTex.width == dstTex.width && srcTex.height == dstTex.height &&
                        srcTex.pixelFormat == dstTex.pixelFormat) {
                        id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                        [bl copyFromTexture:srcTex toTexture:dstTex];
                        [bl endEncoding];
                    } else if (use_mfx && f4_d3d11_metalfx_available()) {
                        if (!sc->metalfx_scaler ||
                            sc->mfx_in_w != srcTex.width || sc->mfx_in_h != srcTex.height ||
                            sc->mfx_out_w != dstTex.width || sc->mfx_out_h != dstTex.height) {
                            if (sc->metalfx_scaler) { CFBridgingRelease(sc->metalfx_scaler); sc->metalfx_scaler = NULL; }
                            id<F4MTLFXSpatialScaler> scaler = create_metalfx_spatial_scaler(
                                mdev, srcTex.width, srcTex.height, srcTex.pixelFormat,
                                dstTex.width, dstTex.height, dstTex.pixelFormat
                            );
                            if (scaler) {
                                sc->metalfx_scaler = (__bridge_retained void *)scaler;
                                sc->mfx_in_w = (uint32_t)srcTex.width;
                                sc->mfx_in_h = (uint32_t)srcTex.height;
                                sc->mfx_out_w = (uint32_t)dstTex.width;
                                sc->mfx_out_h = (uint32_t)dstTex.height;
                            }
                        }
                        if (sc->metalfx_scaler) {
                            id<F4MTLFXSpatialScaler> scaler = (__bridge id<F4MTLFXSpatialScaler>)sc->metalfx_scaler;
                            scaler.colorTexture = srcTex;
                            scaler.outputTexture = dstTex;
                            scaler.inputContentWidth = srcTex.width;
                            scaler.inputContentHeight = srcTex.height;
                            [scaler encodeToCommandBuffer:cb];
                        }
                    } else {
                        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
                        rpd.colorAttachments[0].texture = dstTex;
                        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
                        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
                        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.05, 0.08, 0.06, 1.0);
                        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
                        [enc endEncoding];
                    }
                } else {
                    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
                    rpd.colorAttachments[0].texture = drawable.texture;
                    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
                    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
                    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.05, 0.08, 0.06, 1.0);
                    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
                    [enc endEncoding];
                }
                [cb presentDrawable:drawable];
                [cb commit];
            }
        }
        f4_pacer_wait_present(pacer);
        sc->frames_presented++;
        atomic_fetch_add(&g_total_frames_presented, 1);
    }
    return 0;
}

static int32_t swapchain_get_device(void *self, const void *riid, void **pp_dev) {
    (void)riid;
    F4MetalSwapChainObj *sc = (F4MetalSwapChainObj *)self;
    if (!sc || !sc->dev || !pp_dev) return (int32_t)0x80070057u;
    com_addref(sc->dev);
    *pp_dev = sc->dev;
    return 0;
}

static int32_t swapchain_get_buffer(void *self, uint32_t idx, const void *riid, void **pp_surf) {
    (void)idx; (void)riid;
    F4MetalSwapChainObj *sc = (F4MetalSwapChainObj *)self;
    if (!sc || !sc->backbuffer || !pp_surf) return (int32_t)0x80070057u;
    com_addref(sc->backbuffer);
    *pp_surf = sc->backbuffer;
    return 0;
}

static void ctx_get_device(void *self, void **pp_dev) {
    F4MetalContextObj *ctx = (F4MetalContextObj *)self;
    if (!pp_dev) return;
    if (ctx && ctx->dev) {
        com_addref(ctx->dev);
        *pp_dev = ctx->dev;
    } else {
        *pp_dev = NULL;
    }
}

static void res_get_type(void *self, uint32_t *out_dim) {
    F4ComObj *o = (F4ComObj *)self;
    if (!out_dim) return;
    if (o && o->kind == F4_COM_BUFFER) *out_dim = 1;
    else if (o && o->kind == F4_COM_TEXTURE2D) *out_dim = 3;
    else *out_dim = 0;
}

static void res_get_desc(void *self, void *desc_out) {
    F4ComObj *o = (F4ComObj *)self;
    if (!o || !desc_out) return;
    if (o->kind == F4_COM_BUFFER) {
        F4MetalBufferObj *b = (F4MetalBufferObj *)o;
        F4D3D11BufferDesc *d = (F4D3D11BufferDesc *)desc_out;
        memset(d, 0, sizeof(*d));
        d->ByteWidth = b->byte_width;
        d->BindFlags = b->bind_flags;
        d->StructureByteStride = b->stride;
    } else if (o->kind == F4_COM_TEXTURE2D) {
        F4MetalTexture2DObj *t = (F4MetalTexture2DObj *)o;
        F4D3D11Texture2DDesc *d = (F4D3D11Texture2DDesc *)desc_out;
        memset(d, 0, sizeof(*d));
        d->Width = t->width;
        d->Height = t->height;
        d->MipLevels = t->mip_levels ? t->mip_levels : 1;
        d->ArraySize = t->array_size ? t->array_size : 1;
        d->Format = t->dxgi_format ? t->dxgi_format : 87;
        d->SampleCount = 1;
        d->BindFlags = t->bind_flags;
    }
}

/* ---- DXGI Factory / Adapter / Output COM methods for BSGraphics::InitWindows ---- */
typedef struct F4DxgiModeDesc {
    uint32_t Width, Height;
    uint32_t RefreshNum, RefreshDen;
    uint32_t Format, ScanlineOrdering, Scaling;
} F4DxgiModeDesc;

typedef struct F4DxgiAdapterDesc {
    uint16_t Description[128];
    uint32_t VendorId, DeviceId, SubSysId, Revision;
    size_t DedicatedVideoMemory, DedicatedSystemMemory, SharedSystemMemory;
    uint32_t LuidLow;
    int32_t LuidHigh;
} F4DxgiAdapterDesc;

typedef struct F4DxgiOutputDesc {
    uint16_t DeviceName[32];
    int32_t left, top, right, bottom;
    int32_t AttachedToDesktop;
    uint32_t Rotation;
    void *Monitor;
} F4DxgiOutputDesc;

static int32_t output_get_desc(void *self, void *desc_raw) {
    (void)self;
    if (!desc_raw) return (int32_t)0x80070057u;
    F4DxgiOutputDesc *d = (F4DxgiOutputDesc *)desc_raw;
    memset(d, 0, sizeof(*d));
    const char *nm = "\\\\.\\DISPLAY1";
    for (size_t i = 0; nm[i] && i < 31; ++i) d->DeviceName[i] = (uint16_t)(unsigned char)nm[i];
    d->right = (int32_t)(g_layer_w ? g_layer_w : 1920);
    d->bottom = (int32_t)(g_layer_h ? g_layer_h : 1080);
    d->AttachedToDesktop = 1;
    d->Rotation = 1; /* DXGI_MODE_ROTATION_IDENTITY */
    return 0;
}

static int32_t output_get_display_mode_list(void *self, uint32_t fmt, uint32_t flags, uint32_t *num_modes, void *modes_raw) {
    (void)self; (void)flags;
    if (!num_modes) return (int32_t)0x80070057u;
    static const uint32_t kModes[][2] = {
        { 1280, 720 }, { 1440, 900 }, { 1920, 1080 }, { 2560, 1440 }, { 3840, 2160 }
    };
    const uint32_t count = (uint32_t)(sizeof(kModes) / sizeof(kModes[0]));
    if (!modes_raw) {
        *num_modes = count;
        return 0;
    }
    uint32_t n = *num_modes < count ? *num_modes : count;
    F4DxgiModeDesc *out = (F4DxgiModeDesc *)modes_raw;
    for (uint32_t i = 0; i < n; ++i) {
        memset(&out[i], 0, sizeof(out[i]));
        out[i].Width = kModes[i][0];
        out[i].Height = kModes[i][1];
        out[i].RefreshNum = 60;
        out[i].RefreshDen = 1;
        out[i].Format = fmt ? fmt : 28;
    }
    *num_modes = n;
    return 0;
}

static int32_t adapter_enum_outputs(void *self, uint32_t idx, void **pp_out) {
    (void)self;
    if (!pp_out) return (int32_t)0x80070057u;
    if (idx != 0) { *pp_out = NULL; return (int32_t)0x887A0002u; /* DXGI_ERROR_NOT_FOUND */ }
    F4ComObj *o = (F4ComObj *)f4_rust_calloc(1, sizeof(F4ComObj));
    o->vtbl = g_output_vtbl;
    o->ref_count = 1;
    *pp_out = o;
    return 0;
}

static int32_t adapter_get_desc(void *self, void *desc_raw) {
    (void)self;
    if (!desc_raw) return (int32_t)0x80070057u;
    F4DxgiAdapterDesc *d = (F4DxgiAdapterDesc *)desc_raw;
    memset(d, 0, sizeof(*d));
    const char *gpu_name = "Apple Silicon Metal 3 GPU";
    size_t vram = 4ULL << 30;
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (dev) {
            if (dev.name.UTF8String) gpu_name = dev.name.UTF8String;
            if (dev.recommendedMaxWorkingSetSize > 0) vram = (size_t)dev.recommendedMaxWorkingSetSize;
        }
        for (size_t i = 0; gpu_name[i] && i < 127; ++i) d->Description[i] = (uint16_t)(unsigned char)gpu_name[i];
    }
    d->VendorId = 0x106Bu; /* Apple */
    d->DeviceId = 0x0001u;
    d->DedicatedVideoMemory = vram;
    d->SharedSystemMemory = vram;
    d->LuidLow = 1;
    return 0;
}

static int32_t factory_enum_adapters(void *self, uint32_t idx, void **pp_adapter) {
    (void)self;
    if (!pp_adapter) return (int32_t)0x80070057u;
    if (idx != 0) { *pp_adapter = NULL; return (int32_t)0x887A0002u; /* DXGI_ERROR_NOT_FOUND */ }
    F4ComObj *a = (F4ComObj *)f4_rust_calloc(1, sizeof(F4ComObj));
    a->vtbl = g_adapter_vtbl;
    a->ref_count = 1;
    *pp_adapter = a;
    return 0;
}

static int32_t swapchain_get_fullscreen_state(void *self, int32_t *out_fs, void **out_target) {
    (void)self;
    if (out_fs) *out_fs = 0;
    if (out_target) *out_target = NULL;
    return 0;
}

static int32_t swapchain_get_desc(void *self, void *desc_raw) {
    F4MetalSwapChainObj *sc = (F4MetalSwapChainObj *)self;
    if (!sc || !desc_raw) return (int32_t)0x80070057u;
    uint32_t *dw = (uint32_t *)desc_raw;
    memset(desc_raw, 0, 72);
    dw[0] = sc->width;
    dw[1] = sc->height;
    dw[2] = 60;
    dw[3] = 1;
    dw[4] = 28; /* DXGI_FORMAT_R8G8B8A8_UNORM */
    dw[7] = 1;  /* SampleDesc.Count */
    dw[9] = 0x20;
    dw[10] = 2;
    return 0;
}

/* ---- Master COM Vtable Initialization (exact D3D11 / DXGI slot indices) ---- */
static void init_d3d11_vtables(void) {
    if (g_vtbls_init) return;
    for (int i = 0; i < 12; ++i) g_res_vtbl[i] = (void *)dev_stub_ok;
    g_res_vtbl[0] = (void *)com_qi;
    g_res_vtbl[1] = (void *)com_addref;
    g_res_vtbl[2] = (void *)com_release;
    g_res_vtbl[7] = (void *)res_get_type;
    g_res_vtbl[10] = (void *)res_get_desc;

    for (int i = 0; i < 48; ++i) g_dev_vtbl[i] = (void *)dev_stub_ok;
    g_dev_vtbl[0]  = (void *)com_qi;
    g_dev_vtbl[1]  = (void *)com_addref;
    g_dev_vtbl[2]  = (void *)com_release;
    g_dev_vtbl[3]  = (void *)dev_create_buffer;       /* ID3D11Device::CreateBuffer */
    g_dev_vtbl[4]  = (void *)dev_create_tex1d;        /* ID3D11Device::CreateTexture1D */
    g_dev_vtbl[5]  = (void *)dev_create_tex2d;        /* ID3D11Device::CreateTexture2D */
    g_dev_vtbl[6]  = (void *)dev_create_tex3d;        /* ID3D11Device::CreateTexture3D */
    g_dev_vtbl[7]  = (void *)dev_create_srv;          /* ID3D11Device::CreateShaderResourceView */
    g_dev_vtbl[8]  = (void *)dev_create_uav;          /* ID3D11Device::CreateUnorderedAccessView */
    g_dev_vtbl[9]  = (void *)dev_create_rtv;          /* ID3D11Device::CreateRenderTargetView */
    g_dev_vtbl[10] = (void *)dev_create_dsv;          /* ID3D11Device::CreateDepthStencilView */
    g_dev_vtbl[11] = (void *)dev_create_input_layout; /* ID3D11Device::CreateInputLayout */
    g_dev_vtbl[12] = (void *)dev_create_vs;           /* ID3D11Device::CreateVertexShader */
    g_dev_vtbl[13] = (void *)dev_create_gs;           /* ID3D11Device::CreateGeometryShader */
    g_dev_vtbl[15] = (void *)dev_create_ps;           /* ID3D11Device::CreatePixelShader */
    g_dev_vtbl[16] = (void *)dev_create_hs;           /* ID3D11Device::CreateHullShader */
    g_dev_vtbl[17] = (void *)dev_create_ds;           /* ID3D11Device::CreateDomainShader */
    g_dev_vtbl[18] = (void *)dev_create_cs;           /* ID3D11Device::CreateComputeShader */
    g_dev_vtbl[20] = (void *)dev_create_blend;        /* ID3D11Device::CreateBlendState */
    g_dev_vtbl[21] = (void *)dev_create_dss;          /* ID3D11Device::CreateDepthStencilState */
    g_dev_vtbl[22] = (void *)dev_create_rast;         /* ID3D11Device::CreateRasterizerState */
    g_dev_vtbl[23] = (void *)dev_create_sampler;      /* ID3D11Device::CreateSamplerState */
    g_dev_vtbl[24] = (void *)dev_create_query;        /* ID3D11Device::CreateQuery */
    g_dev_vtbl[25] = (void *)dev_create_query;        /* ID3D11Device::CreatePredicate */
    g_dev_vtbl[27] = (void *)dev_create_deferred_ctx; /* ID3D11Device::CreateDeferredContext */

    for (int i = 0; i < 120; ++i) g_ctx_vtbl[i] = (void *)dev_stub_ok;
    g_ctx_vtbl[0]   = (void *)com_qi;
    g_ctx_vtbl[1]   = (void *)com_addref;
    g_ctx_vtbl[2]   = (void *)com_release;
    g_ctx_vtbl[3]   = (void *)ctx_get_device;
    g_ctx_vtbl[7]   = (void *)ctx_vs_set_cb;
    g_ctx_vtbl[8]   = (void *)ctx_ps_set_srv;
    g_ctx_vtbl[9]   = (void *)ctx_ps_set_shader;
    g_ctx_vtbl[10]  = (void *)ctx_ps_set_samplers;
    g_ctx_vtbl[11]  = (void *)ctx_vs_set_shader;
    g_ctx_vtbl[12]  = (void *)ctx_draw_indexed;
    g_ctx_vtbl[13]  = (void *)ctx_draw;
    g_ctx_vtbl[14]  = (void *)ctx_map;
    g_ctx_vtbl[15]  = (void *)ctx_unmap;
    g_ctx_vtbl[16]  = (void *)ctx_ps_set_cb;
    g_ctx_vtbl[17]  = (void *)ctx_ia_set_il;
    g_ctx_vtbl[18]  = (void *)ctx_ia_set_vb;
    g_ctx_vtbl[19]  = (void *)ctx_ia_set_ib;
    g_ctx_vtbl[20]  = (void *)ctx_draw_indexed_instanced;
    g_ctx_vtbl[21]  = (void *)ctx_draw_instanced;
    g_ctx_vtbl[24]  = (void *)ctx_ia_set_topo;
    g_ctx_vtbl[25]  = (void *)ctx_vs_set_srv;
    g_ctx_vtbl[26]  = (void *)ctx_vs_set_samplers;
    g_ctx_vtbl[29]  = (void *)ctx_get_data;
    g_ctx_vtbl[33]  = (void *)ctx_om_set_rtv;
    g_ctx_vtbl[35]  = (void *)ctx_om_set_blend;
    g_ctx_vtbl[36]  = (void *)ctx_om_set_dss;
    g_ctx_vtbl[41]  = (void *)ctx_dispatch;
    g_ctx_vtbl[43]  = (void *)ctx_rs_set_state;
    g_ctx_vtbl[44]  = (void *)ctx_rs_set_viewports;
    g_ctx_vtbl[45]  = (void *)ctx_rs_set_scissors;
    g_ctx_vtbl[47]  = (void *)ctx_copy_resource;
    g_ctx_vtbl[48]  = (void *)ctx_update_subresource;
    g_ctx_vtbl[50]  = (void *)ctx_clear_rtv;
    g_ctx_vtbl[53]  = (void *)ctx_clear_dsv;
    g_ctx_vtbl[58]  = (void *)ctx_execute_cmdlist;
    g_ctx_vtbl[67]  = (void *)ctx_cs_set_srv;
    g_ctx_vtbl[68]  = (void *)ctx_cs_set_uavs;
    g_ctx_vtbl[69]  = (void *)ctx_cs_set_shader;
    g_ctx_vtbl[70]  = (void *)ctx_cs_set_samplers;
    g_ctx_vtbl[71]  = (void *)ctx_cs_set_cb;
    g_ctx_vtbl[114] = (void *)ctx_finish_cmdlist;

    for (int i = 0; i < 20; ++i) g_sc_vtbl[i] = (void *)dev_stub_ok;
    g_sc_vtbl[0] = (void *)com_qi;
    g_sc_vtbl[1] = (void *)com_addref;
    g_sc_vtbl[2] = (void *)com_release;
    g_sc_vtbl[7] = (void *)swapchain_get_device; /* IDXGIDeviceSubObject::GetDevice */
    g_sc_vtbl[8] = (void *)swapchain_present;    /* IDXGISwapChain::Present */
    g_sc_vtbl[9] = (void *)swapchain_get_buffer; /* IDXGISwapChain::GetBuffer */
    g_sc_vtbl[11] = (void *)swapchain_get_fullscreen_state; /* IDXGISwapChain::GetFullscreenState */
    g_sc_vtbl[12] = (void *)swapchain_get_desc;             /* IDXGISwapChain::GetDesc */

    for (int i = 0; i < 16; ++i) g_factory_vtbl[i] = (void *)dev_stub_ok;
    g_factory_vtbl[0] = (void *)com_qi;
    g_factory_vtbl[1] = (void *)com_addref;
    g_factory_vtbl[2] = (void *)com_release;
    g_factory_vtbl[7] = (void *)factory_enum_adapters;

    for (int i = 0; i < 16; ++i) g_adapter_vtbl[i] = (void *)dev_stub_ok;
    g_adapter_vtbl[0] = (void *)com_qi;
    g_adapter_vtbl[1] = (void *)com_addref;
    g_adapter_vtbl[2] = (void *)com_release;
    g_adapter_vtbl[7] = (void *)adapter_enum_outputs;
    g_adapter_vtbl[8] = (void *)adapter_get_desc;

    for (int i = 0; i < 16; ++i) g_output_vtbl[i] = (void *)dev_stub_ok;
    g_output_vtbl[0] = (void *)com_qi;
    g_output_vtbl[1] = (void *)com_addref;
    g_output_vtbl[2] = (void *)com_release;
    g_output_vtbl[7] = (void *)output_get_desc;
    g_output_vtbl[8] = (void *)output_get_display_mode_list;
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
        id<MTLBuffer> dummyBuf = [mdev newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        memset(dummyBuf.contents, 0, 4096);
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
        td.storageMode = MTLStorageModeShared;
        id<MTLTexture> dummyTex = [mdev newTextureWithDescriptor:td];
        uint32_t white = 0xffffffffu;
        [dummyTex replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:&white bytesPerRow:4];
        MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
        id<MTLSamplerState> dummySamp = [mdev newSamplerStateWithDescriptor:sd];

        F4MetalDeviceObj *dev = (F4MetalDeviceObj *)f4_rust_calloc(1, sizeof(F4MetalDeviceObj));
        dev->base.vtbl = g_dev_vtbl;
        dev->base.ref_count = 1;
        dev->base.kind = F4_COM_DEVICE;
        dev->base.destroy_fn = destroy_device;
        dev->mtl_device = (__bridge_retained void *)mdev;
        dev->mtl_queue = (__bridge_retained void *)q;
        dev->dummy_cbuf = (__bridge_retained void *)dummyBuf;
        dev->dummy_tex = (__bridge_retained void *)dummyTex;
        dev->dummy_sampler = (__bridge_retained void *)dummySamp;

        F4MetalContextObj *ctx = (F4MetalContextObj *)f4_rust_calloc(1, sizeof(F4MetalContextObj));
        ctx->base.vtbl = g_ctx_vtbl;
        ctx->base.ref_count = 1;
        ctx->base.kind = F4_COM_CONTEXT;
        ctx->base.destroy_fn = destroy_context;
        ctx->dev = dev;
        ctx->topology = 4;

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
        uint32_t sc_w = g_layer_w ? g_layer_w : 1920;
        uint32_t sc_h = g_layer_h ? g_layer_h : 1080;
        if (sc_desc) {
            const uint32_t *dw = (const uint32_t *)sc_desc;
            if (dw[0] >= 320 && dw[0] <= 7680 && dw[1] >= 200 && dw[1] <= 4320) {
                sc_w = dw[0];
                sc_h = dw[1];
            }
        }
        fprintf(stderr, "[MacFO4] D3D11CreateDeviceAndSwapChain(%ux%u) -> Metal 3 GPU\n", sc_w, sc_h);
        F4MetalSwapChainObj *sc = (F4MetalSwapChainObj *)f4_rust_calloc(1, sizeof(F4MetalSwapChainObj));
        sc->base.vtbl = g_sc_vtbl;
        sc->base.ref_count = 1;
        sc->base.kind = F4_COM_SWAPCHAIN;
        sc->base.destroy_fn = destroy_swapchain;
        sc->dev = (F4MetalDeviceObj *)dev;
        sc->width = sc_w;
        sc->height = sc_h;
        F4D3D11Texture2DDesc bbDesc = { sc->width, sc->height, 1, 1, 87 /* BGRA8 */, 1, 0, 0, 0x20u | 0x08u, 0, 0 };
        void *bb = NULL;
        if (dev_create_tex2d(dev, &bbDesc, NULL, &bb) == 0) {
            sc->backbuffer = (F4MetalTexture2DObj *)bb;
        }
        *pp_sc = sc;
    }
    return 0;
}

/* End-to-end GPU verification helpers */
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

/* Live end-to-end D3D11 Deferred CommandList + Indexed Draw + Pixel Readback + Compute Dispatch test */
int f4_metal_render_pipeline_smoke(
    const uint8_t *vs_dxbc, size_t vs_len,
    const uint8_t *ps_dxbc, size_t ps_len,
    const uint8_t *cs_dxbc, size_t cs_len,
    uint8_t out_rgba[4],
    float out_compute[4]
) {
    @autoreleasepool {
        void *dev = NULL, *ctx = NULL, *sc = NULL;
        int fl = 0;
        if (f4_shim_D3D11CreateDeviceAndSwapChain(NULL, 1, NULL, 0, NULL, 0, 7, NULL, &sc, &dev, &fl, &ctx) != 0) {
            return -1;
        }
        void **dvt = *(void ***)dev;
        void **cvt = *(void ***)ctx;

        typedef int32_t (*CreateBufFn)(void *, const F4D3D11BufferDesc *, const F4D3D11SubresourceData *, void **);
        typedef int32_t (*CreateTexFn)(void *, const F4D3D11Texture2DDesc *, const F4D3D11SubresourceData *, void **);
        typedef int32_t (*CreateViewFn)(void *, void *, const void *, void **);
        typedef int32_t (*CreateIlFn)(void *, const F4D3D11InputElementDesc *, uint32_t, const void *, size_t, void **);
        typedef int32_t (*CreateShFn)(void *, const void *, size_t, void *, void **);
        typedef int32_t (*CreateDefFn)(void *, uint32_t, void **);

        void *vs = NULL, *ps = NULL, *cs = NULL;
        if (((CreateShFn)dvt[12])(dev, vs_dxbc, vs_len, NULL, &vs) != 0) return -2;
        if (((CreateShFn)dvt[15])(dev, ps_dxbc, ps_len, NULL, &ps) != 0) return -3;
        if (cs_dxbc && cs_len >= 32) {
            if (((CreateShFn)dvt[18])(dev, cs_dxbc, cs_len, NULL, &cs) != 0) return -4;
        }

        /* Create 16x16 RGBA8 offscreen render target */
        F4D3D11Texture2DDesc td = { 16, 16, 1, 1, 28 /* RGBA8 */, 1, 0, 0, 0x20u | 0x08u, 0, 0 };
        void *rt_tex = NULL, *rtv = NULL;
        if (((CreateTexFn)dvt[5])(dev, &td, NULL, &rt_tex) != 0) return -5;
        if (((CreateViewFn)dvt[9])(dev, rt_tex, NULL, &rtv) != 0) return -6;

        /* Fullscreen triangle covering [-1, 1] with green Pip-Boy vertex color */
        float verts[3 * 8] = {
            -1.0f, -1.0f, 0.0f, 1.0f,   0.25f, 1.0f, 0.5f, 1.0f,
             3.0f, -1.0f, 0.0f, 1.0f,   0.25f, 1.0f, 0.5f, 1.0f,
            -1.0f,  3.0f, 0.0f, 1.0f,   0.25f, 1.0f, 0.5f, 1.0f,
        };
        uint32_t indices[3] = { 0, 1, 2 };
        F4D3D11BufferDesc vbd = { sizeof(verts), 0, 1, 0, 0, 32 };
        F4D3D11SubresourceData vbi = { verts, sizeof(verts), 0 };
        F4D3D11BufferDesc ibd = { sizeof(indices), 0, 2, 0, 0, 4 };
        F4D3D11SubresourceData ibi = { indices, sizeof(indices), 0 };
        void *vb = NULL, *ib = NULL;
        if (((CreateBufFn)dvt[3])(dev, &vbd, &vbi, &vb) != 0) return -7;
        if (((CreateBufFn)dvt[3])(dev, &ibd, &ibi, &ib) != 0) return -8;

        F4D3D11InputElementDesc elems[2] = {
            { "POSITION", 0, 2, 0, 0, 0, 0 },
            { "COLOR",    0, 2, 0, 16, 0, 0 },
        };
        void *il = NULL;
        if (((CreateIlFn)dvt[11])(dev, elems, 2, vs_dxbc, vs_len, &il) != 0) return -9;

        /* Record draw sequence onto a DEFERRED Context and replay on Immediate Context! */
        void *def_ctx = NULL, *cmd_list = NULL;
        if (((CreateDefFn)dvt[27])(dev, 0, &def_ctx) != 0) return -10;
        void **dcvt = *(void ***)def_ctx;

        float clearCol[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
        ((void (*)(void *, void *, const float *))dcvt[50])(def_ctx, rtv, clearCol);
        ((void (*)(void *, uint32_t, void *const *, void *))dcvt[33])(def_ctx, 1, &rtv, NULL);
        F4D3D11Viewport vp = { 0, 0, 16, 16, 0, 1 };
        ((void (*)(void *, uint32_t, const F4D3D11Viewport *))dcvt[44])(def_ctx, 1, &vp);
        ((void (*)(void *, void *))dcvt[17])(def_ctx, il);
        uint32_t stride = 32, off = 0;
        ((void (*)(void *, uint32_t, uint32_t, void *const *, const uint32_t *, const uint32_t *))dcvt[18])(def_ctx, 0, 1, &vb, &stride, &off);
        ((void (*)(void *, void *, uint32_t, uint32_t))dcvt[19])(def_ctx, ib, 42, 0);
        ((void (*)(void *, uint32_t))dcvt[24])(def_ctx, 4);
        ((void (*)(void *, void *, void *const *, uint32_t))dcvt[11])(def_ctx, vs, NULL, 0);
        ((void (*)(void *, void *, void *const *, uint32_t))dcvt[9])(def_ctx, ps, NULL, 0);
        ((void (*)(void *, uint32_t, uint32_t, int32_t))dcvt[12])(def_ctx, 3, 0, 0);
        if (((int32_t (*)(void *, int, void **))dcvt[114])(def_ctx, 0, &cmd_list) != 0) return -11;

        /* Replay deferred command list onto Immediate Metal Context */
        ((void (*)(void *, void *, int))cvt[58])(ctx, cmd_list, 0);

        /* Read back center pixel (8,8) directly from Shared Unified Memory Metal texture! */
        F4MetalTexture2DObj *rtObj = (F4MetalTexture2DObj *)rt_tex;
        id<MTLTexture> mt = (__bridge id<MTLTexture>)rtObj->mtl_texture;
        uint8_t px[4] = {0};
        [mt getBytes:px bytesPerRow:16 * 4 fromRegion:MTLRegionMake2D(8, 8, 1, 1) mipmapLevel:0];
        if (out_rgba) memcpy(out_rgba, px, 4);

        /* Optional Compute Shader Dispatch & readback */
        if (cs && out_compute) {
            F4D3D11BufferDesc ubd = { 64, 0, 0x80u, 0, 0, 16 };
            void *ubuf = NULL, *uav = NULL;
            if (((CreateBufFn)dvt[3])(dev, &ubd, NULL, &ubuf) != 0) return -12;
            if (((CreateViewFn)dvt[8])(dev, ubuf, NULL, &uav) != 0) return -13;
            ((void (*)(void *, void *, void *const *, uint32_t))cvt[69])(ctx, cs, NULL, 0);
            ((void (*)(void *, uint32_t, uint32_t, void *const *, const uint32_t *))cvt[68])(ctx, 0, 1, &uav, NULL);
            ((void (*)(void *, uint32_t, uint32_t, uint32_t))cvt[41])(ctx, 4, 1, 1);
            F4D3D11MappedSubresource mapped;
            if (((int32_t (*)(void *, void *, uint32_t, uint32_t, uint32_t, F4D3D11MappedSubresource *))cvt[14])(ctx, ubuf, 0, 1, 0, &mapped) == 0) {
                memcpy(out_compute, mapped.pData, 16);
                ((void (*)(void *, void *, uint32_t))cvt[15])(ctx, ubuf, 0);
            }
            com_release(uav);
            com_release(ubuf);
        }

        com_release(cmd_list);
        com_release(def_ctx);
        com_release(il);
        com_release(ib);
        com_release(vb);
        com_release(rtv);
        com_release(rt_tex);
        if (cs) com_release(cs);
        com_release(ps);
        com_release(vs);
        com_release(sc);
        com_release(ctx);
        com_release(dev);
        return 0;
    }
}

/* Live end-to-end 2-target Deferred PBR MRT G-Buffer + Depth + MetalFX Spatial Scaler (16x16 -> 32x32) GPU test */
int f4_metal_mrt_and_metalfx_smoke(
    const uint8_t *vs_dxbc, size_t vs_len,
    const uint8_t *mrt_ps_dxbc, size_t mrt_ps_len,
    uint8_t out_albedo[4],
    uint8_t out_normal[4],
    uint8_t out_upscaled[4],
    int *out_metalfx_used
) {
    if (out_metalfx_used) *out_metalfx_used = 0;
    @autoreleasepool {
        void *dev = NULL, *ctx = NULL;
        int fl = 0;
        if (f4_shim_D3D11CreateDevice(NULL, 1, NULL, 0, NULL, 0, 7, &dev, &fl, &ctx) != 0) return -1;
        void **dvt = *(void ***)dev;
        void **cvt = *(void ***)ctx;

        typedef int32_t (*CreateBufFn)(void *, const F4D3D11BufferDesc *, const F4D3D11SubresourceData *, void **);
        typedef int32_t (*CreateTexFn)(void *, const F4D3D11Texture2DDesc *, const F4D3D11SubresourceData *, void **);
        typedef int32_t (*CreateViewFn)(void *, void *, const void *, void **);
        typedef int32_t (*CreateIlFn)(void *, const F4D3D11InputElementDesc *, uint32_t, const void *, size_t, void **);
        typedef int32_t (*CreateShFn)(void *, const void *, size_t, void *, void **);
        typedef int32_t (*CreateDssFn)(void *, const F4D3D11DepthStencilDesc *, void **);

        void *vs = NULL, *ps = NULL;
        if (((CreateShFn)dvt[12])(dev, vs_dxbc, vs_len, NULL, &vs) != 0) return -2;
        if (((CreateShFn)dvt[15])(dev, mrt_ps_dxbc, mrt_ps_len, NULL, &ps) != 0) return -3;

        /* 2 G-Buffer color targets (Albedo + Normal, 16x16 RGBA8) + D32_FLOAT Depth target */
        F4D3D11Texture2DDesc ctd = { 16, 16, 1, 1, 28 /* RGBA8 */, 1, 0, 0, 0x20u | 0x08u, 0, 0 };
        F4D3D11Texture2DDesc dtd = { 16, 16, 1, 1, 40 /* D32_FLOAT */, 1, 0, 0, 0x40u, 0, 0 };
        void *alb_tex = NULL, *nrm_tex = NULL, *dep_tex = NULL;
        void *alb_rtv = NULL, *nrm_rtv = NULL, *dsv = NULL, *dss = NULL;
        if (((CreateTexFn)dvt[5])(dev, &ctd, NULL, &alb_tex) != 0) return -4;
        if (((CreateTexFn)dvt[5])(dev, &ctd, NULL, &nrm_tex) != 0) return -5;
        if (((CreateTexFn)dvt[5])(dev, &dtd, NULL, &dep_tex) != 0) return -6;
        if (((CreateViewFn)dvt[9])(dev, alb_tex, NULL, &alb_rtv) != 0) return -7;
        if (((CreateViewFn)dvt[9])(dev, nrm_tex, NULL, &nrm_rtv) != 0) return -8;
        if (((CreateViewFn)dvt[10])(dev, dep_tex, NULL, &dsv) != 0) return -9;
        F4D3D11DepthStencilDesc dsd = { 1, 1, 2, 0, 0xff, 0xff };
        if (((CreateDssFn)dvt[21])(dev, &dsd, &dss) != 0) return -10;

        float verts[3 * 8] = {
            -1.0f, -1.0f, 0.5f, 1.0f,   0.80f, 0.40f, 0.20f, 1.0f,
             3.0f, -1.0f, 0.5f, 1.0f,   0.80f, 0.40f, 0.20f, 1.0f,
            -1.0f,  3.0f, 0.5f, 1.0f,   0.80f, 0.40f, 0.20f, 1.0f,
        };
        F4D3D11BufferDesc vbd = { sizeof(verts), 0, 1, 0, 0, 32 };
        F4D3D11SubresourceData vbi = { verts, sizeof(verts), 0 };
        void *vb = NULL, *il = NULL;
        if (((CreateBufFn)dvt[3])(dev, &vbd, &vbi, &vb) != 0) return -11;
        F4D3D11InputElementDesc elems[2] = {
            { "POSITION", 0, 2, 0, 0, 0, 0 },
            { "COLOR",    0, 2, 0, 16, 0, 0 },
        };
        if (((CreateIlFn)dvt[11])(dev, elems, 2, vs_dxbc, vs_len, &il) != 0) return -12;

        float clr0[4] = {0, 0, 0, 1};
        ((void (*)(void *, void *, const float *))cvt[50])(ctx, alb_rtv, clr0);
        ((void (*)(void *, void *, const float *))cvt[50])(ctx, nrm_rtv, clr0);
        ((void (*)(void *, void *, uint32_t, float, uint8_t))cvt[53])(ctx, dsv, 1, 1.0f, 0);

        void *rtvs[2] = { alb_rtv, nrm_rtv };
        ((void (*)(void *, uint32_t, void *const *, void *))cvt[33])(ctx, 2, rtvs, dsv);
        ((void (*)(void *, void *, uint32_t))cvt[36])(ctx, dss, 0);
        F4D3D11Viewport vp = { 0, 0, 16, 16, 0, 1 };
        ((void (*)(void *, uint32_t, const F4D3D11Viewport *))cvt[44])(ctx, 1, &vp);
        ((void (*)(void *, void *))cvt[17])(ctx, il);
        uint32_t stride = 32, off = 0;
        ((void (*)(void *, uint32_t, uint32_t, void *const *, const uint32_t *, const uint32_t *))cvt[18])(ctx, 0, 1, &vb, &stride, &off);
        ((void (*)(void *, uint32_t))cvt[24])(ctx, 4);
        ((void (*)(void *, void *, void *const *, uint32_t))cvt[11])(ctx, vs, NULL, 0);
        ((void (*)(void *, void *, void *const *, uint32_t))cvt[9])(ctx, ps, NULL, 0);
        ((void (*)(void *, uint32_t, uint32_t))cvt[13])(ctx, 3, 0);

        id<MTLTexture> mtAlb = (__bridge id<MTLTexture>)((F4MetalTexture2DObj *)alb_tex)->mtl_texture;
        id<MTLTexture> mtNrm = (__bridge id<MTLTexture>)((F4MetalTexture2DObj *)nrm_tex)->mtl_texture;
        uint8_t pxA[4] = {0}, pxN[4] = {0}, pxU[4] = {0};
        [mtAlb getBytes:pxA bytesPerRow:16 * 4 fromRegion:MTLRegionMake2D(8, 8, 1, 1) mipmapLevel:0];
        [mtNrm getBytes:pxN bytesPerRow:16 * 4 fromRegion:MTLRegionMake2D(8, 8, 1, 1) mipmapLevel:0];
        if (out_albedo) memcpy(out_albedo, pxA, 4);
        if (out_normal) memcpy(out_normal, pxN, 4);

        /* Live GPU MetalFX Spatial Upscale (16x16 G-Buffer Albedo -> 32x32 upscaled output) */
        F4MetalDeviceObj *devObj = (F4MetalDeviceObj *)dev;
        id<MTLDevice> mdev = (__bridge id<MTLDevice>)devObj->mtl_device;
        id<MTLCommandQueue> mq = (__bridge id<MTLCommandQueue>)devObj->mtl_queue;
        id<F4MTLFXSpatialScaler> scaler = create_metalfx_spatial_scaler(
            mdev, 16, 16, MTLPixelFormatRGBA8Unorm, 32, 32, MTLPixelFormatRGBA8Unorm
        );
        if (scaler) {
            MTLTextureDescriptor *inDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:NO];
            inDesc.storageMode = MTLStorageModePrivate;
            inDesc.usage = [scaler colorTextureUsage] | MTLTextureUsageShaderRead;
            id<MTLTexture> mfxIn = [mdev newTextureWithDescriptor:inDesc];

            MTLTextureDescriptor *outDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:32 height:32 mipmapped:NO];
            outDesc.storageMode = MTLStorageModePrivate;
            outDesc.usage = [scaler outputTextureUsage] | MTLTextureUsageRenderTarget | MTLTextureUsageShaderWrite;
            id<MTLTexture> mfxOut = [mdev newTextureWithDescriptor:outDesc];

            MTLTextureDescriptor *readDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:32 height:32 mipmapped:NO];
            readDesc.storageMode = MTLStorageModeShared;
            readDesc.usage = MTLTextureUsageShaderRead;
            id<MTLTexture> mfxRead = [mdev newTextureWithDescriptor:readDesc];

            if (mfxIn && mfxOut && mfxRead) {
                id<MTLCommandBuffer> cb = [mq commandBuffer];
                id<MTLBlitCommandEncoder> bl1 = [cb blitCommandEncoder];
                [bl1 copyFromTexture:mtAlb toTexture:mfxIn];
                [bl1 endEncoding];

                scaler.colorTexture = mfxIn;
                scaler.outputTexture = mfxOut;
                scaler.inputContentWidth = 16;
                scaler.inputContentHeight = 16;
                [scaler encodeToCommandBuffer:cb];

                id<MTLBlitCommandEncoder> bl2 = [cb blitCommandEncoder];
                [bl2 copyFromTexture:mfxOut toTexture:mfxRead];
                [bl2 endEncoding];

                [cb commit];
                [cb waitUntilCompleted];
                if (cb.status == MTLCommandBufferStatusCompleted) {
                    [mfxRead getBytes:pxU bytesPerRow:32 * 4 fromRegion:MTLRegionMake2D(16, 16, 1, 1) mipmapLevel:0];
                    if (out_upscaled) memcpy(out_upscaled, pxU, 4);
                    if (out_metalfx_used) *out_metalfx_used = 1;
                }
            }
        }

        com_release(il);
        com_release(vb);
        com_release(dss);
        com_release(dsv);
        com_release(nrm_rtv);
        com_release(alb_rtv);
        com_release(dep_tex);
        com_release(nrm_tex);
        com_release(alb_tex);
        com_release(ps);
        com_release(vs);
        com_release(ctx);
        com_release(dev);
        return 0;
    }
}
