# MacFO4 Technical Architecture (v0.3.0)

## 1. Compiling `momusdigital/f4_decomp` Natively to Apple Silicon (`arm64`)

`f4_decomp` matches 273,058 of 273,101 functions (99.98% of code bytes) of *Fallout 4* PC `1.10.163` in MSVC 2012 x64 C++. Porting natively to macOS `arm64` preserves two critical ABI invariants:

1. **Data-model & C++ ABI parity with `Fallout4.exe` `.rdata`/`.data`**:
   - Win64 is **LLP64** (`sizeof(long) == 4`, `sizeof(wchar_t) == 2`), whereas macOS ARM64 is **LP64** (`sizeof(long) == 8`, `sizeof(wchar_t) == 4`).
   - Objects allocated by Creation Engine embed vtable pointers (`self->vfptr = DAT_142c489e8`) following the **Microsoft C++ ABI**.
2. **x86 SIMD Intrinsics & MSVC-2012 Language Semantics**:
   - All 206 SSE/SSE2/SSSE3/SSE4, DirectXMath (`XMFLOAT4A`, `XMVECTORI32`, `XMMatrix*`), and interlocked intrinsics lower directly to ARM64 NEON/LLVM vectors via `include/wincompat/`.
   - Compiled with `-fdelayed-template-parsing`, exact MSVC-2012 SSO `std::string` / `std::vector` / `std::deque` / `std::function` / `_Func_base` layouts, and automated compatibility handling for MSVC anonymous-namespace `extern`s and split `f4staging` blocks — achieving **99.26% pass rate (537/541 sampled units, 5,209 ARM64 functions exported, zero IR retarget errors)**.

### Two-Stage Clang MSVC-ARM64 LLVM IR Retargeting (`tools/f4_compile.py` + `tools/f4_ir_retarget.py`)

```
f4_decomp C++ (.cpp) + include/wincompat/ (MSVC LLP64 + NEON vector SIMD unions)
       │
       ▼  clang++ --target=aarch64-pc-windows-msvc -fms-compatibility -fdelayed-template-parsing -std=c++20 -S -emit-llvm
Windows ARM64 LLVM IR (.ll)   [Exact LLP64, wchar_t=2, MSVC vtables, native ARM64 NEON vectors]
       │
       ▼  tools/f4_ir_retarget.py
Apple Silicon LLVM IR (.ll)   [arm64-apple-macos14.0 triple, COFF stripped, symbols bound to f4fn_<va> / f4dat_<va>]
       │
       ▼  clang -target arm64-apple-macos14.0 -O2 -c -x ir
Native Apple Silicon Mach-O (.o) + f4_func_table.c (sorted VA -> native ARM64 fn + PE .rdata/.data binding table)
```

- **PE `.reloc` + `.rdata`/`.data` Binding (`runtime/src/f4_pe_loader.c`, `tools/f4_link_table.py`)**: Maps the user's `Fallout4.exe` (1.10.163), verifies the 16 SHA-256 probes, rewrites `.reloc` (`IMAGE_REL_BASED_DIR64`) vtable pointers to compiled ARM64 functions, resolves the PE IAT to macOS/Rust shims, and synchronizes relocated `.rdata`/`.data`/IAT slots directly into compiled `f4dat_*`/`f4imp_*` host slots via `f4_pe_bind_data_symbols()`.
- **Cross-ABI C++ EH & SEH Unwind Runtime (`runtime/src/f4_eh_unwind.c`)**: Implements thread-local SEH/EH frame stack (`f4_eh_try_invoke`), `_CxxThrowException` (`0xE06D7363`), `RaiseException`, `RtlUnwindEx`, `__CxxFrameHandler3`, `__C_specific_handler`, `SetUnhandledExceptionFilter`, and MSVC STL `_X*` throw helpers.

## 2. Rust Performance Core (`rust/f4_rust_core` -> `libf4_rust_core.a`)

Zero external crate downloads required (builds offline using Rust `std` + macOS system `libz`):

| Module | Role | Inspired By |
|---|---|---|
| `alloc.rs` | Sharded 16-byte-aligned size-class slab allocator (32B–4KiB + large `std::alloc`) | `OpenFO4` / `mimalloc` |
| `cache.rs` | Weight-bounded concurrent tick-LRU `SharedCache<K, V>` with `OnceLock` single-flight dedup | `OpenFO4/shared_cache.rs` |
| `ba2.rs` | Zero-copy `BTDX` BA2 **v1 + Next-Gen v7/v8** (`GNRL` + `DX10`) reader, zlib + pure-Rust LZ4 decompressor & v7/v8 → v1 transcoder | `OpenFO4/BA2Sharp` |
| `vfs.rs` | Case-insensitive Windows → APFS virtual filesystem + mod overlay + BA2 mounting | `OpenFO4` & `MacBeth` |
| `plugins.rs` | TES4 binary header parser, Base-Game-Only & optional-DLC filtered load order writer with automatic missing-master guard | `OpenFO4` & `MacBeth` |
| `dxbc.rs` | 50+ opcode D3D11 DXBC SM4/SM5 → MSL 3.0 compiler (VS/PS/GS/HS/DS/CS, Deferred PBR MRT `SV_Target0..7` + `SV_Depth`, PCF shadow sampling, Compute UAVs, `[[user(locN)]]` varying linkage) + persistent hash disk cache | `OpenFO4/shader_translator` |
| `dds.rs` | DDS/DX10 header parser & native Apple Silicon `DXGI_FORMAT` → `MTLPixelFormat` BC1–BC7 table | Metal 3 |
| `audio.rs` | Bethesda `.fuz` / `.wav` / `.xwm` inspector & Z-up 3D spatial stereo mixer | `OpenFO4/audio` |
| `savegame.rs` | Fallout 4 `FO4_SAVEGAME` (`.fos`) binary header parser for Steam Auto-Cloud verification | `MacBeth` |

## 3. Metal 3 D3D11 Renderer, Native ARM64 F4SE, Optional DLCs & Steam Integration

- **Metal 3 D3D11 Immediate & Deferred Context Renderer (`runtime/src/f4_d3d11_metal.m`)**: Full COM-ABI `ID3D11Device`, `ID3D11DeviceContext`, `ID3D11CommandList`, `IDXGISwapChain`, `MTLBuffer` / `MTLTexture` (Apple Silicon Unified Memory `MTLStorageModeShared`), RTV/DSV/SRV/UAV views, `MTLRenderPipelineState` & `MTLComputePipelineState` caching, `Draw`/`DrawIndexed`/`DrawInstanced`/`Dispatch`, Deferred Context record/replay, and runtime **Apple MetalFX (`MTLFXSpatialScaler`)** detection. Verified live on Apple Silicon GPU rendering indexed triangles via a Deferred CommandList with exact RGBA pixel readback and Compute UAV execution.
- **Native ARM64 F4SE 0.6.23 Host (`runtime/src/f4_f4se.c`, `runtime/include/f4_f4se.h`)**: Loads Apple Silicon `.dylib` plugins from `Data/F4SE/Plugins/`, executes `F4SEPlugin_Query` & `F4SEPlugin_Load`, dispatches lifecycle messages, runs queued tasks, hooks co-save serialization, and cleanly skips legacy Win64 `.dll` plugins.
- **Modular Base-Game-Only & Optional DLC Policy (`tools/dlc_manager.py`, `tools/mod_manager.py`, `runtime/src/f4_steam.c`, `macos/F4ModManager.m`)**: Base Game Only (`0/6 DLCs`) or any custom DLC subset flows consistently from SteamCMD depot selection through `Plugins.txt`/`DLCList.txt`, missing-master mod filtering, MO2/FOMOD import, and `ISteamApps::BIsDlcInstalled`.
- **Steamworks, Steam Overlay & Steam Play (`runtime/src/f4_steam.c`, `macos/F4SteamLauncher.c`, `tools/steam_play.py`)**: Supports `AppID 377160` + optional DLC AppIDs (`435870`–`540810`), Valve's `gameoverlayrenderer.dylib`, ARM64 `libsteam_api.dylib`, and `macfo4_proton` Auto-Cloud save symlinking.
