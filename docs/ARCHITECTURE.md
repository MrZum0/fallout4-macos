# MacFO4 Technical Architecture (v0.7.0)

## 1. MacBeth-Inspired Native AppKit Downloader, Converter & Installer

Rebuilt from scratch in pure Objective-C AppKit (`installer/MacFO4Installer.m`, `installer/F4TaskRunner.{h,m}`, `tools/download_progress.py`, `quick-install.sh`) following [`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth)'s single-window native macOS ergonomics:

- **Deterministic Single-Window Layout (`F4FlippedView`)**: Toolchain status card, 4-tab segmented source selector (`Local Files`, `Download from Steam`, `Download from GOG`, `BA2 & Mod Tools`), Base-Only / All / Custom DLC selection, Destination picker, 2-column Options box (including both fast cached `WinMain` boot closure and 1-click **Full 27,045-unit ARM64 build `--decomp-full`** toggle), progress bar, and `visibleFrame`-clamped collapsible Build Log.
- **In-App POSIX PTY Task Runner (`F4TaskRunner` + `tools/download_progress.py`)**: Runs `steamcmd` and `gogdl` inside a real POSIX PTY (`openpty`) with `NSActivityIdleSystemSleepDisabled` sleep prevention and child process tree teardown (`pkill -TERM -P`). Detects password, Steam Guard / 2FA, and Steam Mobile App prompts via `@@PROMPT` markers and streams user input from an `NSSecureTextField` straight to the PTY without ever spawning Terminal or logging credentials.
- **Structured Telemetry & Self-Updater**: Parses `@@STEP i/7`, `@@DL_PROGRESS pct msg`, `@@PROGRESS pct`, `@@DONE path`, and `@@ERROR msg`. Checks GitHub Releases (`installer-version.json` + `.sha256`), downloads updated DMGs with SHA-256 verification, mounts via `hdiutil attach -nobrowse`, verifies `codesign --verify --deep --strict`, atomically swaps the `.app` bundle, and supports headless `--self-update-test`.

## 2. Compiling All 27,045 `momusdigital/f4_decomp` Units Natively to Apple Silicon (`arm64`)

`f4_decomp` matches 273,058 of 273,101 functions (99.98% of code bytes) of *Fallout 4* PC `1.10.163` in MSVC 2012 x64 C++. Our two-stage LLVM IR retargeter (`tools/f4_compile.py` + `tools/f4_ir_retarget.py`) preserves Win64 LLP64 struct layouts, `wchar_t == 2`, Microsoft C++ vtables, and 206 SSE/DirectXMath/interlocked intrinsics lowered to ARM64 NEON vectors:

- **Full-Tree Compilation & Cross-ABI Bring-Up (`v0.7.0`)**:
  - **26,544 / 27,045 units compiled natively to ARM64 (98.15%) — `260,927` native ARM64 functions linked**, **`159,526` live PE `.rdata` vtables patched**, **`335` PE IAT imports resolved**, and **0 duplicate/undefined linker errors**.
  - **Win64 MSVC `sret` ABI Retargeting & SHA-1 Long-Symbol Disambiguation (`tools/f4_ir_retarget.py`)**: Rewrites MSVC `inreg sret(...)` hidden aggregate return pointers (`x0`/`x1` + return in `x0`), ensures `StringDataPtr` matches Win64 `sret` ABI, and appends 12-char SHA-1 digests to `> 120`-char mangled identifiers so Clang `.cold.1` helpers never collide with parent functions.
  - **Zero-JIT ARM64 Multiple-Inheritance `this`-Adjuster Thunk Synthesizer (`runtime/src/f4_pe_loader.c`)**: 4,096-slot static ARM64 trampoline pool (`sub x0, x0, #off; br target`) automatically patching secondary vtable adjusters across RTTI (`CompleteObjectLocator`), No-RTTI (`/GR-` Scaleform/Havok via Mach-O `__TEXT,__text` prologue analysis), `.pdata` shrink-wrapped chains, and Win64 leaf target functions.
  - **XAudio2 2.7 COM + Lazy Metal 3 Shaders + Apple Silicon 16 KB `VirtualAlloc` + `OVERLAPPED` File I/O**: Routes XAudio2 2.7 COM directly into CoreAudio 48 kHz stereo (`f4_xaudio2.c`), compiles `Shaders011.fxp` lazily to Metal 3 (~2s), supports 16 KB Apple Silicon page alignment in `VirtualAlloc` and Win32 `OVERLAPPED` BA2/loose reads (`f4_win32_fs.c`), and aligns `RefCountImplCore`, `TreeRoot::NodeData`, `ShapeDataInterface`, `BSTScatterTableBase` (`0x141615900`), and `bhkWorld` (`spWorldNP` at `+0x70`, `bhkWorld::Init` `0x141d712c0`) to exact `Fallout4.exe 1.10.163` layouts.
  - **Live Verified Apple Silicon Metal 3 Boot Milestones (`v0.7.0`)**: **0 main-thread faults** across `__tmainCRTStartup` → **`18,149` native static C++ constructors (`_initterm`, 0 faults)** → `WinMain` → `InitGame` → `Fallout4.ccc` → Havok 2014.1 init → `RegisterClassA` / `CreateWindowExA` → Metal 3 D3D11 SwapChain (`Frame 1 Presented`) → `Shaders011.fxp` lazy Metal 3 pipeline → `BSAudioManager` (XAudio2 2.7 → live CoreAudio 48 kHz) → Scaleform GFx 4.3 (`FontConfig.txt`, `fonts_en.swf`, `fonts_console.swf`, `DrawTextManager`) → **100% `FaderMenu.swf` & `LoadingMenu.swf`** (full AS3 VM boot, ABC bytecode, shared library imports, `StyledText`, `FontManager` & render capture) → `ButtonBarMenu.swf` → Animation `ClipGeneratorData` + `BSPathing` + `TESDataHandler` (`Fallout4.esm`) + **full Havok 2014.1 `bhkWorldM`/`hknpBSWorld` physics world construction** → main thread cleanly waiting in `FUN_140cbcea0` (`WaitForSingleObjectEx`) for background init jobs.
  - **Live Metal 3 Boot Diagnostics HUD & Per-Thread `sigaltstack` EH (`macos/F4App.m`, `runtime/src/f4_eh_unwind.c`, `runtime/src/f4_win32_kernel.c`)**: Renders a 720×380 Pip-Boy Boot HUD showing live Frame 1 / `Main::Init` progress until multi-frame rendering (`frames >= 2`) starts, with `dladdr` fault-symbol reporting, 8 MB worker-thread stacks with per-thread EH isolation, and `sigaltstack` stack-overflow diagnostics.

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
