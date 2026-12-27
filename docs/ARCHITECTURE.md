# MacFO4 Technical Architecture

## 1. Compiling `momusdigital/f4_decomp` Natively to Apple Silicon (`arm64`)

`f4_decomp` matches 273,058 of 273,101 functions (99.98% of code bytes) of *Fallout 4* PC `1.10.163` in MSVC 2012 x64 C++. Porting directly to macOS `arm64` faces two core ABI constraints:

1. **Data-model & C++ ABI parity with `Fallout4.exe` `.rdata`/`.data`**:
   - Win64 is **LLP64** (`sizeof(long) == 4`, `sizeof(wchar_t) == 2`), whereas macOS ARM64 is **LP64** (`sizeof(long) == 8`, `sizeof(wchar_t) == 4`).
   - Objects allocated by Creation Engine embed vtable pointers (`self->vfptr = DAT_142c489e8`) following the **Microsoft C++ ABI** (single virtual destructor slot, MSVC struct packing/RTTI).
2. **x86 SIMD Intrinsics**:
   - Across all 27,045 files of `f4_decomp`, there are **zero inline `__asm` blocks** and **206 unique intrinsics** (`_mm_*` SSE/SSE2/SSSE3/SSE4 + `_Interlocked*` + `_BitScan*` + `__rdtsc`).

### Solution: Two-Stage Clang MSVC-ARM64 LLVM IR Retargeting (`tools/f4_compile.py` + `tools/f4_ir_retarget.py`)

```
f4_decomp C++ (.cpp) + include/wincompat/ (MSVC LLP64 + NEON vector SIMD unions)
       │
       ▼  clang++ --target=aarch64-pc-windows-msvc -fms-compatibility -std=c++20 -S -emit-llvm
Windows ARM64 LLVM IR (.ll)   [Exact LLP64, wchar_t=2, MSVC vtables, native ARM64 NEON vectors]
       │
       ▼  tools/f4_ir_retarget.py
Apple Silicon LLVM IR (.ll)   [arm64-apple-macos14.0 triple, COFF stripped, symbols bound to f4fn_<va> / f4dat_<va>]
       │
       ▼  clang -target arm64-apple-macos14.0 -O2 -c -x ir
Native Apple Silicon Mach-O (.o) + f4_func_table.c (sorted VA -> native ARM64 function table)
```

- Staging units (`src/f4staging/f4blk_*.cpp`) that contain multiple `// @f4 0x...` `namespace f4m_<addr>` blocks with differing local `extern "C"` prototypes are automatically split per block and re-combined via `ld -r -arch arm64`.
- At runtime, `runtime/src/f4_pe_loader.c` maps the user's `Fallout4.exe` (1.10.163) sections, verifies the 15 SHA-256 probes from `f4_decomp/build/image_check.json`, walks `.reloc` (`IMAGE_REL_BASED_DIR64`) to rewrite every `.rdata`/`.data` vtable slot & callback targeting `.text` to the compiled native ARM64 function pointer, and patches the PE IAT to our macOS/Rust shims.

## 2. Rust Performance Core (`rust/f4_rust_core` -> `libf4_rust_core.a`)

Zero external crate downloads required (builds offline in ~1.2s using Rust `std` + macOS system `libz`):

| Module | Role | Inspired By |
|---|---|---|
| `alloc.rs` | Sharded 16-byte-aligned size-class slab allocator (32B–4KiB + large `std::alloc`) | `OpenFO4` / `mimalloc` |
| `cache.rs` | Weight-bounded concurrent tick-LRU `SharedCache<K, V>` with `OnceLock` single-flight dedup | `OpenFO4/shared_cache.rs` |
| `ba2.rs` | Zero-copy `BTDX` BA2 **v1 + Next-Gen v7/v8** (`GNRL` + `DX10`) reader, zlib + pure-Rust LZ4 block decompressor & v7/v8 → v1 transcoder | `OpenFO4/BA2Sharp` |
| `vfs.rs` | Case-insensitive Windows → APFS virtual filesystem + mod overlay + BA2 mounting | `OpenFO4` & `MacBeth` |
| `plugins.rs` | TES4 binary header parser, All-6-DLC scanner, topological `MAST` load-order sorter | `OpenFO4` & `MacBeth` |
| `dxbc.rs` | D3D11 DXBC SM4/SM5 container & bytecode translator → Metal Shading Language (MSL 3.0) + persistent hash disk cache | `OpenFO4/shader_translator` |
| `dds.rs` | DDS/DX10 header parser & native Apple Silicon `DXGI_FORMAT` → `MTLPixelFormat` BC1–BC7 table | Metal 3 |
| `audio.rs` | Bethesda `.fuz` / `.wav` / `.xwm` inspector & Z-up 3D spatial stereo mixer | `OpenFO4/audio` |
| `savegame.rs` | Fallout 4 `FO4_SAVEGAME` (`.fos`) binary header parser for Steam Cloud verification | `MacBeth` |

## 3. Native Apple Silicon Presentation, Audio, Input & Steam Integration

- **Metal D3D11 (`runtime/src/f4_d3d11_metal.m`)**: COM-ABI `IDXGIFactory1`, `IDXGISwapChain`, `ID3D11Device`, `ID3D11DeviceContext` compiling DXBC shaders via Rust `f4-dxbc` directly onto `MTLDevice` (`newLibraryWithSource:`) with optional `libdxmt.dylib` backend selection and MetalFX spatial upscaling toggle.
- **Steamworks & Steam Play (`runtime/src/f4_steam.c`, `macos/F4SteamLauncher.c`, `tools/steam_play.py`)**: Full `AppID 377160` + all 6 DLC AppIDs (`435870`, `435880`, `435881`, `480630`, `480631`, `490650`) support with Valve's `gameoverlayrenderer.dylib`, ARM64 `libsteam_api.dylib`, and `macfo4_proton` Auto-Cloud save symlinking.
