# MacFO4 Technical Architecture (v0.6.0)

## 1. MacBeth-Inspired Native AppKit Downloader, Converter & Installer

Rebuilt from scratch in pure Objective-C AppKit (`installer/MacFO4Installer.m`, `installer/F4TaskRunner.{h,m}`, `tools/download_progress.py`, `quick-install.sh`) following [`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth)'s single-window native macOS ergonomics:

- **Deterministic Single-Window Layout (`F4FlippedView`)**: Toolchain status card, 4-tab segmented source selector (`Local Files`, `Download from Steam`, `Download from GOG`, `BA2 & Mod Tools`), Base-Only / All / Custom DLC selection, Destination picker, 2-column Options box (including both fast cached `WinMain` boot closure and 1-click **Full 27,045-unit ARM64 build `--decomp-full`** toggle), progress bar, and `visibleFrame`-clamped collapsible Build Log.
- **In-App POSIX PTY Task Runner (`F4TaskRunner` + `tools/download_progress.py`)**: Runs `steamcmd` and `gogdl` inside a real POSIX PTY (`openpty`) with `NSActivityIdleSystemSleepDisabled` sleep prevention and child process tree teardown (`pkill -TERM -P`). Detects password, Steam Guard / 2FA, and Steam Mobile App prompts via `@@PROMPT` markers and streams user input from an `NSSecureTextField` straight to the PTY without ever spawning Terminal or logging credentials.
- **Structured Telemetry & Self-Updater**: Parses `@@STEP i/7`, `@@DL_PROGRESS pct msg`, `@@PROGRESS pct`, `@@DONE path`, and `@@ERROR msg`. Checks GitHub Releases (`installer-version.json` + `.sha256`), downloads updated DMGs with SHA-256 verification, mounts via `hdiutil attach -nobrowse`, verifies `codesign --verify --deep --strict`, atomically swaps the `.app` bundle, and supports headless `--self-update-test`.

## 2. Compiling All 27,045 `momusdigital/f4_decomp` Units Natively to Apple Silicon (`arm64`)

`f4_decomp` matches 273,058 of 273,101 functions (99.98% of code bytes) of *Fallout 4* PC `1.10.163` in MSVC 2012 x64 C++. Our two-stage LLVM IR retargeter (`tools/f4_compile.py` + `tools/f4_ir_retarget.py`) preserves Win64 LLP64 struct layouts, `wchar_t == 2`, Microsoft C++ vtables, and 206 SSE/DirectXMath/interlocked intrinsics lowered to ARM64 NEON vectors:

- **Full-Tree Compilation & Cross-ABI Bring-Up (`v0.6.0`)**:
  - **26,402 / 27,045 units compiled natively to ARM64 (97.62%) — `259,472` native ARM64 functions linked into an 84 MB `Fallout4` binary**, **`157,371` live PE `.rdata` vtables patched**, **`330` PE IAT imports resolved**, and **0 duplicate/undefined linker errors**.
  - **Win64 MSVC `sret` ABI Retargeting (`tools/f4_ir_retarget.py`)**: Rewrites MSVC `inreg sret(...)` hidden aggregate return pointers so Darwin ARM64 passes them in `x0` (free functions) or `x1` (member functions after `this`) and returns them in `x0`, matching Win64 MSVC callers instead of Darwin's `x8` convention.
  - **87 Zero-Overhead ARM64 IAT Tail-Branch Thunks (`tools/f4_link_table.py`)**: Binds Fallout 4's 6-byte PE IAT jump thunks (`0x142936c00..0x1429380ff`: `memset`/`memcpy`/`memmove`/`_initterm`/`_initterm_e`/`D3D11CreateDeviceAndSwapChain`/`CreateDXGIFactory`/`GFSDK_SSAO_CreateContext_D3D11`/all `libm`) and MSVC global `operator new`/`delete` via 1-instruction `b _target` trampolines.
  - **Direct Live PE `.rdata`/`.data`/`.bss` Addressing + Anonymous `?A0x` Vtables + 4 KB TLS**: Maps `Fallout4.exe` (`1.10.163`) at `0x140000000`, binds `?A0x` anonymous-namespace PE vtables (`va >= 0x142c17000`), expands Mach-O `_Thread_local` slots to 4 KB (for `ThreadScrapHeap`), implements true Win32 `VirtualAlloc` `MEM_COMMIT`/`MEM_DECOMMIT`, fixes MSVC 32-byte `std::string` SSO `assign`, aligns `BSShadowLight::SetShadowMapCount` to PE vtable slot 11 (`+0x58`), and archives all 26,402 objects in O(N) via single-pass `libtool -static -filelist` + single-pass `nm -g`.
  - **Live Verified Apple Silicon Metal 3 Boot Milestones (`v0.6.0`)**: `__tmainCRTStartup` → `pre_c_init` → **`18,054` native Fallout 4 static C++ constructors (`_initterm`)** → `WinMain` → `InitGame` → `MemoryManager`/`ScrapHeap`/`BSSmallBlockAllocator` → `BSResource`/`LooseFileStream` → `RegSettingCollection`/`INISettingCollection` → `ControlMap` → **Havok 2014.1 (`bhkWorld::InitSystem` / `hkBaseSystem::init`)** → `RegisterClassA('Fallout4')` → `CreateWindowExA(1280×720)` → **`CreateDXGIFactory` → `D3D11CreateDeviceAndSwapChain` (Apple Silicon Metal 3 GPU, Texture1D/2D/3D, DepthStencil, SRV, Query, ClearState)** → `Main::Main()` → multi-threaded `BSXAudio2Audio` → `BSShadowDirectionalLight` → **First Live Metal 3 `IDXGISwapChain::Present()` Frame (`frames=1`)**.
  - **Expanded Metal 3 Boot Diagnostics HUD & Per-Thread `sigaltstack` EH (`macos/F4App.m`, `runtime/src/f4_eh_unwind.c`, `runtime/src/f4_win32_kernel.c`)**: Renders a 720×380 Pip-Boy Boot HUD with zero text clipping, live `dladdr` fault-symbol reporting, 8 MB worker-thread stacks with per-thread EH isolation, and `sigaltstack` stack-overflow diagnostics.

## 3. Rust Performance Core (`rust/f4_rust_core` -> `libf4_rust_core.a`)

Zero external crate downloads required (builds offline using Rust `std` + macOS system `libz`):

| Module | Role | Inspired By |
|---|---|---|
| `alloc.rs` | Sharded 16-byte-aligned size-class slab allocator (32B–4KiB + large `std::alloc`) | `OpenFO4` / `mimalloc` |
| `cache.rs` | Weight-bounded concurrent tick-LRU `SharedCache<K, V>` with `OnceLock` single-flight dedup | `OpenFO4/shared_cache.rs` |
| `ba2.rs` | Zero-copy `BTDX` BA2 **v1 + Next-Gen v7/v8** (`GNRL` + `DX10`) reader, zlib + pure-Rust LZ4 decompressor & v7/v8 → v1 transcoder | `OpenFO4/BA2Sharp` |
| `vfs.rs` | Case-insensitive Windows → APFS virtual filesystem + mod overlay + BA2 mounting | `OpenFO4` & `MacBeth` |
| `plugins.rs` | TES4 binary header parser, Base-Game-Only & optional-DLC filtered load order writer with automatic missing-master guard | `OpenFO4` & `MacBeth` |
| `dxbc.rs` | 50+ opcode D3D11 DXBC SM4/SM5 → MSL 3.0 compiler (VS/PS/GS/HS/DS/CS, Deferred PBR MRT `SV_Target0..7` + `SV_Depth`, PCF shadows, Compute UAVs, `[[user(locN)]]` varying linkage) + persistent hash disk cache | `OpenFO4/shader_translator` |
| `dds.rs` | DDS/DX10 header parser & native Apple Silicon `DXGI_FORMAT` → `MTLPixelFormat` BC1–BC7 table | Metal 3 |
| `audio.rs` | Bethesda `.fuz` / `.wav` / `.xwm` inspector & Z-up 3D spatial stereo mixer | `OpenFO4/audio` |
| `savegame.rs` | Fallout 4 `FO4_SAVEGAME` (`.fos`) binary header parser for Steam Auto-Cloud verification | `MacBeth` |

## 4. Metal 3 + MetalFX Renderer, AVFoundation Bink2, Havok Frame Pacer, XAudio2 & ARM64 F4SE

- **Metal 3 D3D11 Renderer + Live GPU MetalFX (`runtime/src/f4_d3d11_metal.m`)**: Full COM-ABI `ID3D11Device`, `ID3D11DeviceContext`, `ID3D11CommandList`, `IDXGISwapChain`, `MTLBuffer`/`MTLTexture` (Unified Memory `Shared` for color/buffers, `Private` for depth-stencil & MetalFX), PSO/CSO caching, Deferred Context record/replay, **2-target Deferred PBR MRT G-Buffer (`SV_Target0` Albedo + `SV_Target1` Normal + `D32_FLOAT` Depth)**, and runtime-bound **Apple `MTLFXSpatialScaler`** encoding in `Present` and smoke tests — verified live on Apple Silicon GPU.
- **Unified Havok High-FPS Frame Pacer (`runtime/include/f4_frame_pacing.h`, `runtime/src/f4_frame_pacing.c`)**: Single-owner pacing planner (`METAL_VSYNC` vs `CPU_HYBRID` sleep+spin) preventing stacked limiters, with dynamic Creation Engine Havok `fMaxTime` scaling (`1/60s` for 60 Hz, `1/120s` for 120 Hz ProMotion) and safe `[1/240s, 1/20s]` delta clamping.
- **Hardware AVFoundation Bink2 Video Bridge (`runtime/src/f4_bink2.m`)**: Implements all 12 `bink2w64.dll` imports, parses real Bink1 (`BIK*`) / Bink2 (`KB2*`) binary headers, decodes native `.mp4`/`.mov` sidecars or cached `ffmpeg` VideoToolbox transcodes via `AVAssetReader` (`kCVPixelFormatType_32BGRA`), and blits directly into D3D11 staging buffers.
- **COM-ABI CoreAudio XAudio2 + X3DAudio (`runtime/src/f4_xaudio2.c`)**: Implements `XAudio2Create`, `IXAudio2`, `IXAudio2MasteringVoice`, `IXAudio2SourceVoice` (16-bit PCM & 32-bit float queued buffers, 3D stereo pan matrices), Rust `f4_audio_mix_3d_stereo`, and CoreAudio `AudioUnit` (`kAudioUnitSubType_DefaultOutput`) real-time render callback.
- **Native ARM64 F4SE 0.6.23 Host (`runtime/src/f4_f4se.c`) & Modular DLC/Steam Play (`tools/dlc_manager.py`, `tools/mod_manager.py`, `tools/steam_play.py`)**: Native `.dylib` F4SE plugins, MO2/FOMOD import with missing-DLC-master guard, `0–6` optional DLC support, and `macfo4_proton` Steam Auto-Cloud integration.
