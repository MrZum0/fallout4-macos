#pragma once
#include <windows.h>

typedef enum DXGI_FORMAT {
    DXGI_FORMAT_UNKNOWN = 0,
    DXGI_FORMAT_R32G32B32A32_FLOAT = 2,
    DXGI_FORMAT_R16G16B16A16_FLOAT = 10,
    DXGI_FORMAT_R16G16B16A16_UNORM = 11,
    DXGI_FORMAT_R10G10B10A2_UNORM = 24,
    DXGI_FORMAT_R11G11B10_FLOAT = 26,
    DXGI_FORMAT_R8G8B8A8_UNORM = 28,
    DXGI_FORMAT_R8G8B8A8_UNORM_SRGB = 29,
    DXGI_FORMAT_R16G16_FLOAT = 34,
    DXGI_FORMAT_D32_FLOAT = 40,
    DXGI_FORMAT_R32_FLOAT = 41,
    DXGI_FORMAT_D24_UNORM_S8_UINT = 45,
    DXGI_FORMAT_R8G8_UNORM = 49,
    DXGI_FORMAT_R16_FLOAT = 54,
    DXGI_FORMAT_R8_UNORM = 61,
    DXGI_FORMAT_BC1_UNORM = 71,
    DXGI_FORMAT_BC1_UNORM_SRGB = 72,
    DXGI_FORMAT_BC2_UNORM = 74,
    DXGI_FORMAT_BC2_UNORM_SRGB = 75,
    DXGI_FORMAT_BC3_UNORM = 77,
    DXGI_FORMAT_BC3_UNORM_SRGB = 78,
    DXGI_FORMAT_BC4_UNORM = 80,
    DXGI_FORMAT_BC4_SNORM = 81,
    DXGI_FORMAT_BC5_UNORM = 83,
    DXGI_FORMAT_BC5_SNORM = 84,
    DXGI_FORMAT_B8G8R8A8_UNORM = 87,
    DXGI_FORMAT_B8G8R8A8_UNORM_SRGB = 91,
    DXGI_FORMAT_BC6H_UF16 = 95,
    DXGI_FORMAT_BC6H_SF16 = 96,
    DXGI_FORMAT_BC7_UNORM = 98,
    DXGI_FORMAT_BC7_UNORM_SRGB = 99
} DXGI_FORMAT;

typedef enum D3D_FEATURE_LEVEL {
    D3D_FEATURE_LEVEL_9_1 = 0x9100,
    D3D_FEATURE_LEVEL_10_0 = 0xa000,
    D3D_FEATURE_LEVEL_10_1 = 0xa100,
    D3D_FEATURE_LEVEL_11_0 = 0xb000,
    D3D_FEATURE_LEVEL_11_1 = 0xb100
} D3D_FEATURE_LEVEL;

typedef enum D3D_DRIVER_TYPE {
    D3D_DRIVER_TYPE_UNKNOWN = 0,
    D3D_DRIVER_TYPE_HARDWARE = 1,
    D3D_DRIVER_TYPE_REFERENCE = 2,
    D3D_DRIVER_TYPE_NULL = 3,
    D3D_DRIVER_TYPE_SOFTWARE = 4,
    D3D_DRIVER_TYPE_WARP = 5
} D3D_DRIVER_TYPE;

typedef enum D3D11_USAGE {
    D3D11_USAGE_DEFAULT = 0,
    D3D11_USAGE_IMMUTABLE = 1,
    D3D11_USAGE_DYNAMIC = 2,
    D3D11_USAGE_STAGING = 3
} D3D11_USAGE;

typedef enum D3D11_MAP {
    D3D11_MAP_READ = 1,
    D3D11_MAP_WRITE = 2,
    D3D11_MAP_READ_WRITE = 3,
    D3D11_MAP_WRITE_DISCARD = 4,
    D3D11_MAP_WRITE_NO_OVERWRITE = 5
} D3D11_MAP;

typedef enum DXGI_MODE_SCANLINE_ORDER {
    DXGI_MODE_SCANLINE_ORDER_UNSPECIFIED = 0,
    DXGI_MODE_SCANLINE_ORDER_PROGRESSIVE = 1,
    DXGI_MODE_SCANLINE_ORDER_UPPER_FIELD_FIRST = 2,
    DXGI_MODE_SCANLINE_ORDER_LOWER_FIELD_FIRST = 3
} DXGI_MODE_SCANLINE_ORDER;

typedef enum DXGI_MODE_SCALING {
    DXGI_MODE_SCALING_UNSPECIFIED = 0,
    DXGI_MODE_SCALING_CENTERED = 1,
    DXGI_MODE_SCALING_STRETCHED = 2
} DXGI_MODE_SCALING;

typedef enum DXGI_SWAP_EFFECT {
    DXGI_SWAP_EFFECT_DISCARD = 0,
    DXGI_SWAP_EFFECT_SEQUENTIAL = 1,
    DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL = 3,
    DXGI_SWAP_EFFECT_FLIP_DISCARD = 4
} DXGI_SWAP_EFFECT;

typedef enum DXGI_SWAP_CHAIN_FLAG {
    DXGI_SWAP_CHAIN_FLAG_NONPREROTATED = 1,
    DXGI_SWAP_CHAIN_FLAG_ALLOW_MODE_SWITCH = 2,
    DXGI_SWAP_CHAIN_FLAG_GDI_COMPATIBLE = 4
} DXGI_SWAP_CHAIN_FLAG;

typedef enum DXGI_MODE_ROTATION {
    DXGI_MODE_ROTATION_UNSPECIFIED = 0,
    DXGI_MODE_ROTATION_IDENTITY = 1,
    DXGI_MODE_ROTATION_ROTATE90 = 2,
    DXGI_MODE_ROTATION_ROTATE180 = 3,
    DXGI_MODE_ROTATION_ROTATE270 = 4
} DXGI_MODE_ROTATION;

#define DXGI_USAGE_SHADER_INPUT 0x00000010u
#define DXGI_USAGE_RENDER_TARGET_OUTPUT 0x00000020u
#define DXGI_USAGE_BACK_BUFFER 0x00000040u
#define DXGI_MWA_NO_WINDOW_CHANGES 1u
#define DXGI_MWA_NO_ALT_ENTER 2u
#define DXGI_MWA_NO_PRINT_SCREEN 4u

typedef struct DXGI_RATIONAL { UINT Numerator, Denominator; } DXGI_RATIONAL;
typedef struct DXGI_SAMPLE_DESC { UINT Count, Quality; } DXGI_SAMPLE_DESC;
typedef struct DXGI_MODE_DESC {
    UINT Width, Height;
    DXGI_RATIONAL RefreshRate;
    DXGI_FORMAT Format;
    DXGI_MODE_SCANLINE_ORDER ScanlineOrdering;
    DXGI_MODE_SCALING Scaling;
} DXGI_MODE_DESC;
typedef struct DXGI_SWAP_CHAIN_DESC {
    DXGI_MODE_DESC BufferDesc;
    DXGI_SAMPLE_DESC SampleDesc;
    UINT BufferUsage, BufferCount;
    HWND OutputWindow;
    BOOL Windowed;
    DXGI_SWAP_EFFECT SwapEffect;
    UINT Flags;
} DXGI_SWAP_CHAIN_DESC;
typedef struct DXGI_ADAPTER_DESC {
    WCHAR Description[128];
    UINT VendorId, DeviceId, SubSysId, Revision;
    SIZE_T DedicatedVideoMemory, DedicatedSystemMemory, SharedSystemMemory;
    LUID AdapterLuid;
} DXGI_ADAPTER_DESC;
typedef struct DXGI_OUTPUT_DESC {
    WCHAR DeviceName[32];
    RECT DesktopCoordinates;
    BOOL AttachedToDesktop;
    DXGI_MODE_ROTATION Rotation;
    HMONITOR Monitor;
} DXGI_OUTPUT_DESC;

typedef struct D3D11_BUFFER_DESC {
    UINT ByteWidth;
    D3D11_USAGE Usage;
    UINT BindFlags, CPUAccessFlags, MiscFlags, StructureByteStride;
} D3D11_BUFFER_DESC;

typedef struct D3D11_TEXTURE2D_DESC {
    UINT Width, Height, MipLevels, ArraySize;
    DXGI_FORMAT Format;
    DXGI_SAMPLE_DESC SampleDesc;
    D3D11_USAGE Usage;
    UINT BindFlags, CPUAccessFlags, MiscFlags;
} D3D11_TEXTURE2D_DESC;

typedef struct D3D11_SUBRESOURCE_DATA {
    const void *pSysMem;
    UINT SysMemPitch, SysMemSlicePitch;
} D3D11_SUBRESOURCE_DATA;

typedef struct D3D11_MAPPED_SUBRESOURCE {
    void *pData;
    UINT RowPitch, DepthPitch;
} D3D11_MAPPED_SUBRESOURCE;

typedef struct D3D11_VIEWPORT {
    FLOAT TopLeftX, TopLeftY, Width, Height, MinDepth, MaxDepth;
} D3D11_VIEWPORT;

typedef struct D3D11_BOX { UINT left, top, front, right, bottom, back; } D3D11_BOX;
typedef struct D3D11_INPUT_ELEMENT_DESC {
    LPCSTR SemanticName;
    UINT SemanticIndex;
    DXGI_FORMAT Format;
    UINT InputSlot, AlignedByteOffset, InputSlotClass, InstanceDataStepRate;
} D3D11_INPUT_ELEMENT_DESC;

#ifdef __cplusplus
struct IUnknown {
    virtual HRESULT WINAPI QueryInterface(REFIID riid, void **ppvObject) = 0;
    virtual ULONG WINAPI AddRef(void) = 0;
    virtual ULONG WINAPI Release(void) = 0;
};
struct ID3D11Device;
struct ID3D11DeviceChild : public IUnknown {
    virtual void WINAPI GetDevice(ID3D11Device **ppDevice) = 0;
    virtual HRESULT WINAPI GetPrivateData(REFIID guid, UINT *pDataSize, void *pData) = 0;
    virtual HRESULT WINAPI SetPrivateData(REFIID guid, UINT DataSize, const void *pData) = 0;
    virtual HRESULT WINAPI SetPrivateDataInterface(REFIID guid, const IUnknown *pData) = 0;
};
struct ID3D11Resource : public ID3D11DeviceChild {
    virtual void WINAPI GetType(UINT *pResourceDimension) = 0;
    virtual void WINAPI SetEvictionPriority(UINT EvictionPriority) = 0;
    virtual UINT WINAPI GetEvictionPriority(void) = 0;
};
struct ID3D11Buffer : public ID3D11Resource {
    virtual void WINAPI GetDesc(D3D11_BUFFER_DESC *pDesc) = 0;
};
struct ID3D11Texture2D : public ID3D11Resource {
    virtual void WINAPI GetDesc(D3D11_TEXTURE2D_DESC *pDesc) = 0;
};
struct ID3D11View : public ID3D11DeviceChild {
    virtual void WINAPI GetResource(ID3D11Resource **ppResource) = 0;
};
struct ID3D11RenderTargetView : public ID3D11View {};
struct ID3D11DepthStencilView : public ID3D11View {};
struct ID3D11ShaderResourceView : public ID3D11View {};
struct ID3D11UnorderedAccessView : public ID3D11View {};
struct ID3D11VertexShader : public ID3D11DeviceChild {};
struct ID3D11PixelShader : public ID3D11DeviceChild {};
struct ID3D11ComputeShader : public ID3D11DeviceChild {};
struct ID3D11GeometryShader : public ID3D11DeviceChild {};
struct ID3D11HullShader : public ID3D11DeviceChild {};
struct ID3D11DomainShader : public ID3D11DeviceChild {};
struct ID3D11InputLayout : public ID3D11DeviceChild {};
struct ID3D11SamplerState : public ID3D11DeviceChild {};
struct ID3D11BlendState : public ID3D11DeviceChild {};
struct ID3D11DepthStencilState : public ID3D11DeviceChild {};
struct ID3D11RasterizerState : public ID3D11DeviceChild {};
struct ID3D11CommandList : public ID3D11DeviceChild {
    virtual UINT WINAPI GetContextFlags(void) = 0;
};
struct ID3D11ClassInstance : public ID3D11DeviceChild {};
struct ID3D11Query : public ID3D11DeviceChild {};
struct ID3D11Predicate : public ID3D11Query {};
struct ID3D11DeviceContext : public ID3D11DeviceChild {
    virtual void WINAPI VSSetConstantBuffers(UINT StartSlot, UINT NumBuffers, ID3D11Buffer *const *ppConstantBuffers) = 0;
    virtual void WINAPI PSSetShaderResources(UINT StartSlot, UINT NumViews, ID3D11ShaderResourceView *const *ppShaderResourceViews) = 0;
    virtual void WINAPI PSSetShader(ID3D11PixelShader *pPixelShader, ID3D11ClassInstance *const *ppClassInstances, UINT NumClassInstances) = 0;
    virtual void WINAPI PSSetSamplers(UINT StartSlot, UINT NumSamplers, ID3D11SamplerState *const *ppSamplers) = 0;
    virtual void WINAPI VSSetShader(ID3D11VertexShader *pVertexShader, ID3D11ClassInstance *const *ppClassInstances, UINT NumClassInstances) = 0;
    virtual void WINAPI DrawIndexed(UINT IndexCount, UINT StartIndexLocation, INT BaseVertexLocation) = 0;
    virtual void WINAPI Draw(UINT VertexCount, UINT StartVertexLocation) = 0;
    virtual HRESULT WINAPI Map(ID3D11Resource *pResource, UINT Subresource, D3D11_MAP MapType, UINT MapFlags, D3D11_MAPPED_SUBRESOURCE *pMappedResource) = 0;
    virtual void WINAPI Unmap(ID3D11Resource *pResource, UINT Subresource) = 0;
    virtual void WINAPI PSSetConstantBuffers(UINT StartSlot, UINT NumBuffers, ID3D11Buffer *const *ppConstantBuffers) = 0;
    virtual void WINAPI IASetInputLayout(ID3D11InputLayout *pInputLayout) = 0;
    virtual void WINAPI IASetVertexBuffers(UINT StartSlot, UINT NumBuffers, ID3D11Buffer *const *ppVertexBuffers, const UINT *pStrides, const UINT *pOffsets) = 0;
    virtual void WINAPI IASetIndexBuffer(ID3D11Buffer *pIndexBuffer, DXGI_FORMAT Format, UINT Offset) = 0;
    virtual void WINAPI DrawIndexedInstanced(UINT IndexCountPerInstance, UINT InstanceCount, UINT StartIndexLocation, INT BaseVertexLocation, UINT StartInstanceLocation) = 0;
    virtual void WINAPI DrawInstanced(UINT VertexCountPerInstance, UINT InstanceCount, UINT StartVertexLocation, UINT StartInstanceLocation) = 0;
    virtual void WINAPI GSSetConstantBuffers(UINT StartSlot, UINT NumBuffers, ID3D11Buffer *const *ppConstantBuffers) = 0;
    virtual void WINAPI GSSetShader(ID3D11GeometryShader *pShader, ID3D11ClassInstance *const *ppClassInstances, UINT NumClassInstances) = 0;
    virtual void WINAPI IASetPrimitiveTopology(UINT Topology) = 0;
    virtual void WINAPI VSSetShaderResources(UINT StartSlot, UINT NumViews, ID3D11ShaderResourceView *const *ppShaderResourceViews) = 0;
    virtual void WINAPI VSSetSamplers(UINT StartSlot, UINT NumSamplers, ID3D11SamplerState *const *ppSamplers) = 0;
    virtual void WINAPI Begin(ID3D11Query *pAsync) = 0;
    virtual void WINAPI End(ID3D11Query *pAsync) = 0;
    virtual HRESULT WINAPI GetData(ID3D11Query *pAsync, void *pData, UINT DataSize, UINT GetDataFlags) = 0;
    virtual void WINAPI SetPredication(ID3D11Predicate *pPredicate, BOOL PredicateValue) = 0;
    virtual void WINAPI GSSetShaderResources(UINT StartSlot, UINT NumViews, ID3D11ShaderResourceView *const *ppShaderResourceViews) = 0;
    virtual void WINAPI GSSetSamplers(UINT StartSlot, UINT NumSamplers, ID3D11SamplerState *const *ppSamplers) = 0;
    virtual void WINAPI OMSetRenderTargets(UINT NumViews, ID3D11RenderTargetView *const *ppRenderTargetViews, ID3D11DepthStencilView *pDepthStencilView) = 0;
    virtual void WINAPI OMSetRenderTargetsAndUnorderedAccessViews(UINT NumRTVs, ID3D11RenderTargetView *const *ppRenderTargetViews, ID3D11DepthStencilView *pDepthStencilView, UINT UAVStartSlot, UINT NumUAVs, ID3D11UnorderedAccessView *const *ppUnorderedAccessViews, const UINT *pUAVInitialCounts) = 0;
    virtual void WINAPI OMSetBlendState(ID3D11BlendState *pBlendState, const FLOAT BlendFactor[4], UINT SampleMask) = 0;
    virtual void WINAPI OMSetDepthStencilState(ID3D11DepthStencilState *pDepthStencilState, UINT StencilRef) = 0;
    virtual void WINAPI SOSetTargets(UINT NumBuffers, ID3D11Buffer *const *ppSOTargets, const UINT *pOffsets) = 0;
    virtual void WINAPI DrawAuto(void) = 0;
    virtual void WINAPI DrawIndexedInstancedIndirect(ID3D11Buffer *pBufferForArgs, UINT AlignedByteOffsetForArgs) = 0;
    virtual void WINAPI DrawInstancedIndirect(ID3D11Buffer *pBufferForArgs, UINT AlignedByteOffsetForArgs) = 0;
    virtual void WINAPI Dispatch(UINT ThreadGroupCountX, UINT ThreadGroupCountY, UINT ThreadGroupCountZ) = 0;
    virtual void WINAPI DispatchIndirect(ID3D11Buffer *pBufferForArgs, UINT AlignedByteOffsetForArgs) = 0;
    virtual void WINAPI RSSetState(ID3D11RasterizerState *pRasterizerState) = 0;
    virtual void WINAPI RSSetViewports(UINT NumViewports, const D3D11_VIEWPORT *pViewports) = 0;
    virtual void WINAPI RSSetScissorRects(UINT NumRects, const RECT *pRects) = 0;
    virtual void WINAPI CopySubresourceRegion(ID3D11Resource *pDstResource, UINT DstSubresource, UINT DstX, UINT DstY, UINT DstZ, ID3D11Resource *pSrcResource, UINT SrcSubresource, const D3D11_BOX *pSrcBox) = 0;
    virtual void WINAPI CopyResource(ID3D11Resource *pDstResource, ID3D11Resource *pSrcResource) = 0;
    virtual void WINAPI UpdateSubresource(ID3D11Resource *pDstResource, UINT DstSubresource, const D3D11_BOX *pDstBox, const void *pSrcData, UINT SrcRowPitch, UINT SrcDepthPitch) = 0;
    virtual void WINAPI CopyStructureCount(ID3D11Buffer *pDstBuffer, UINT DstAlignedByteOffset, ID3D11UnorderedAccessView *pSrcView) = 0;
    virtual void WINAPI ClearRenderTargetView(ID3D11RenderTargetView *pRenderTargetView, const FLOAT ColorRGBA[4]) = 0;
    virtual void WINAPI ClearUnorderedAccessViewUint(ID3D11UnorderedAccessView *pUnorderedAccessView, const UINT Values[4]) = 0;
    virtual void WINAPI ClearUnorderedAccessViewFloat(ID3D11UnorderedAccessView *pUnorderedAccessView, const FLOAT Values[4]) = 0;
    virtual void WINAPI ClearDepthStencilView(ID3D11DepthStencilView *pDepthStencilView, UINT ClearFlags, FLOAT Depth, BYTE Stencil) = 0;
    virtual void WINAPI GenerateMips(ID3D11ShaderResourceView *pShaderResourceView) = 0;
    virtual void WINAPI SetResourceMinLOD(ID3D11Resource *pResource, FLOAT MinLOD) = 0;
    virtual FLOAT WINAPI GetResourceMinLOD(ID3D11Resource *pResource) = 0;
    virtual void WINAPI ResolveSubresource(ID3D11Resource *pDstResource, UINT DstSubresource, ID3D11Resource *pSrcResource, UINT SrcSubresource, DXGI_FORMAT Format) = 0;
    virtual void WINAPI ExecuteCommandList(ID3D11CommandList *pCommandList, BOOL RestoreContextState) = 0;
    virtual void WINAPI HSSetShaderResources(UINT StartSlot, UINT NumViews, ID3D11ShaderResourceView *const *ppShaderResourceViews) = 0;
    virtual void WINAPI HSSetShader(ID3D11HullShader *pHullShader, ID3D11ClassInstance *const *ppClassInstances, UINT NumClassInstances) = 0;
    virtual void WINAPI HSSetSamplers(UINT StartSlot, UINT NumSamplers, ID3D11SamplerState *const *ppSamplers) = 0;
    virtual void WINAPI HSSetConstantBuffers(UINT StartSlot, UINT NumBuffers, ID3D11Buffer *const *ppConstantBuffers) = 0;
    virtual void WINAPI DSSetShaderResources(UINT StartSlot, UINT NumViews, ID3D11ShaderResourceView *const *ppShaderResourceViews) = 0;
    virtual void WINAPI DSSetShader(ID3D11DomainShader *pDomainShader, ID3D11ClassInstance *const *ppClassInstances, UINT NumClassInstances) = 0;
    virtual void WINAPI DSSetSamplers(UINT StartSlot, UINT NumSamplers, ID3D11SamplerState *const *ppSamplers) = 0;
    virtual void WINAPI DSSetConstantBuffers(UINT StartSlot, UINT NumBuffers, ID3D11Buffer *const *ppConstantBuffers) = 0;
    virtual void WINAPI CSSetShaderResources(UINT StartSlot, UINT NumViews, ID3D11ShaderResourceView *const *ppShaderResourceViews) = 0;
    virtual void WINAPI CSSetUnorderedAccessViews(UINT StartSlot, UINT NumUAVs, ID3D11UnorderedAccessView *const *ppUnorderedAccessViews, const UINT *pUAVInitialCounts) = 0;
    virtual void WINAPI CSSetShader(ID3D11ComputeShader *pComputeShader, ID3D11ClassInstance *const *ppClassInstances, UINT NumClassInstances) = 0;
    virtual void WINAPI CSSetSamplers(UINT StartSlot, UINT NumSamplers, ID3D11SamplerState *const *ppSamplers) = 0;
    virtual void WINAPI CSSetConstantBuffers(UINT StartSlot, UINT NumBuffers, ID3D11Buffer *const *ppConstantBuffers) = 0;
};
struct ID3D11Device : public IUnknown {
    virtual HRESULT WINAPI CreateBuffer(const D3D11_BUFFER_DESC *pDesc, const D3D11_SUBRESOURCE_DATA *pInitialData, ID3D11Buffer **ppBuffer) = 0;
    virtual HRESULT WINAPI CreateTexture1D(const void *pDesc, const D3D11_SUBRESOURCE_DATA *pInitialData, void **ppTexture1D) = 0;
    virtual HRESULT WINAPI CreateTexture2D(const D3D11_TEXTURE2D_DESC *pDesc, const D3D11_SUBRESOURCE_DATA *pInitialData, ID3D11Texture2D **ppTexture2D) = 0;
    virtual HRESULT WINAPI CreateTexture3D(const void *pDesc, const D3D11_SUBRESOURCE_DATA *pInitialData, void **ppTexture3D) = 0;
    virtual HRESULT WINAPI CreateShaderResourceView(ID3D11Resource *pResource, const void *pDesc, ID3D11ShaderResourceView **ppSRView) = 0;
    virtual HRESULT WINAPI CreateUnorderedAccessView(ID3D11Resource *pResource, const void *pDesc, ID3D11UnorderedAccessView **ppUAView) = 0;
    virtual HRESULT WINAPI CreateRenderTargetView(ID3D11Resource *pResource, const void *pDesc, ID3D11RenderTargetView **ppRTView) = 0;
    virtual HRESULT WINAPI CreateDepthStencilView(ID3D11Resource *pResource, const void *pDesc, ID3D11DepthStencilView **ppDepthStencilView) = 0;
    virtual HRESULT WINAPI CreateInputLayout(const D3D11_INPUT_ELEMENT_DESC *pInputElementDescs, UINT NumElements, const void *pShaderBytecodeWithInputSignature, SIZE_T BytecodeLength, ID3D11InputLayout **ppInputLayout) = 0;
    virtual HRESULT WINAPI CreateVertexShader(const void *pShaderBytecode, SIZE_T BytecodeLength, void *pClassLinkage, ID3D11VertexShader **ppVertexShader) = 0;
    virtual HRESULT WINAPI CreateGeometryShader(const void *pShaderBytecode, SIZE_T BytecodeLength, void *pClassLinkage, ID3D11GeometryShader **ppGeometryShader) = 0;
    virtual HRESULT WINAPI CreateGeometryShaderWithStreamOutput(const void *pShaderBytecode, SIZE_T BytecodeLength, const void *pSODeclaration, UINT NumEntries, const UINT *pBufferStrides, UINT NumStrides, UINT RasterizedStream, void *pClassLinkage, ID3D11GeometryShader **ppGeometryShader) = 0;
    virtual HRESULT WINAPI CreatePixelShader(const void *pShaderBytecode, SIZE_T BytecodeLength, void *pClassLinkage, ID3D11PixelShader **ppPixelShader) = 0;
    virtual HRESULT WINAPI CreateHullShader(const void *pShaderBytecode, SIZE_T BytecodeLength, void *pClassLinkage, ID3D11HullShader **ppHullShader) = 0;
    virtual HRESULT WINAPI CreateDomainShader(const void *pShaderBytecode, SIZE_T BytecodeLength, void *pClassLinkage, ID3D11DomainShader **ppDomainShader) = 0;
    virtual HRESULT WINAPI CreateComputeShader(const void *pShaderBytecode, SIZE_T BytecodeLength, void *pClassLinkage, ID3D11ComputeShader **ppComputeShader) = 0;
};
struct IDXGIObject : public IUnknown {
    virtual HRESULT WINAPI SetPrivateData(REFIID Name, UINT DataSize, const void *pData) = 0;
    virtual HRESULT WINAPI SetPrivateDataInterface(REFIID Name, const IUnknown *pUnknown) = 0;
    virtual HRESULT WINAPI GetPrivateData(REFIID Name, UINT *pDataSize, void *pData) = 0;
    virtual HRESULT WINAPI GetParent(REFIID riid, void **ppParent) = 0;
};
struct IDXGIOutput : public IDXGIObject {
    virtual HRESULT WINAPI GetDesc(void *pDesc) = 0;
    virtual HRESULT WINAPI GetDisplayModeList(DXGI_FORMAT EnumFormat, UINT Flags, UINT *pNumModes, DXGI_MODE_DESC *pDesc) = 0;
};
struct IDXGIAdapter : public IDXGIObject {
    virtual HRESULT WINAPI EnumOutputs(UINT Output, IDXGIOutput **ppOutput) = 0;
    virtual HRESULT WINAPI GetDesc(void *pDesc) = 0;
};
struct IDXGIFactory : public IDXGIObject {
    virtual HRESULT WINAPI EnumAdapters(UINT Adapter, IDXGIAdapter **ppAdapter) = 0;
    virtual HRESULT WINAPI MakeWindowAssociation(HWND WindowHandle, UINT Flags) = 0;
};
struct IDXGISwapChain : public IDXGIObject {
    virtual HRESULT WINAPI GetDevice(REFIID riid, void **ppDevice) = 0;
    virtual HRESULT WINAPI Present(UINT SyncInterval, UINT Flags) = 0;
    virtual HRESULT WINAPI GetBuffer(UINT Buffer, REFIID riid, void **ppSurface) = 0;
};
#else
typedef struct ID3D11Device ID3D11Device;
typedef struct ID3D11DeviceContext ID3D11DeviceContext;
typedef struct ID3D11Resource ID3D11Resource;
typedef struct ID3D11Buffer ID3D11Buffer;
typedef struct ID3D11Texture2D ID3D11Texture2D;
typedef struct ID3D11RenderTargetView ID3D11RenderTargetView;
typedef struct ID3D11DepthStencilView ID3D11DepthStencilView;
typedef struct ID3D11ShaderResourceView ID3D11ShaderResourceView;
typedef struct ID3D11UnorderedAccessView ID3D11UnorderedAccessView;
typedef struct ID3D11VertexShader ID3D11VertexShader;
typedef struct ID3D11PixelShader ID3D11PixelShader;
typedef struct ID3D11ComputeShader ID3D11ComputeShader;
typedef struct ID3D11GeometryShader ID3D11GeometryShader;
typedef struct ID3D11HullShader ID3D11HullShader;
typedef struct ID3D11DomainShader ID3D11DomainShader;
typedef struct ID3D11InputLayout ID3D11InputLayout;
typedef struct ID3D11SamplerState ID3D11SamplerState;
typedef struct ID3D11BlendState ID3D11BlendState;
typedef struct ID3D11DepthStencilState ID3D11DepthStencilState;
typedef struct ID3D11RasterizerState ID3D11RasterizerState;
typedef struct IDXGISwapChain IDXGISwapChain;
typedef struct IDXGIAdapter IDXGIAdapter;
typedef struct IDXGIFactory IDXGIFactory;
#endif

#ifdef __cplusplus
extern "C" {
#endif
HRESULT WINAPI D3D11CreateDevice(
    IDXGIAdapter *pAdapter, D3D_DRIVER_TYPE DriverType, HMODULE Software, UINT Flags,
    const D3D_FEATURE_LEVEL *pFeatureLevels, UINT FeatureLevels, UINT SDKVersion,
    ID3D11Device **ppDevice, D3D_FEATURE_LEVEL *pFeatureLevel, ID3D11DeviceContext **ppImmediateContext);
HRESULT WINAPI D3D11CreateDeviceAndSwapChain(
    IDXGIAdapter *pAdapter, D3D_DRIVER_TYPE DriverType, HMODULE Software, UINT Flags,
    const D3D_FEATURE_LEVEL *pFeatureLevels, UINT FeatureLevels, UINT SDKVersion,
    const DXGI_SWAP_CHAIN_DESC *pSwapChainDesc, IDXGISwapChain **ppSwapChain,
    ID3D11Device **ppDevice, D3D_FEATURE_LEVEL *pFeatureLevel, ID3D11DeviceContext **ppImmediateContext);
HRESULT WINAPI CreateDXGIFactory(REFIID riid, void **ppFactory);
HRESULT WINAPI CreateDXGIFactory1(REFIID riid, void **ppFactory);
#ifdef __cplusplus
}
#endif
