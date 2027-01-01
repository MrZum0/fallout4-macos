# MacFO4 Technical Architecture (v0.5.0)

## 1. MacBeth-Inspired Native AppKit Downloader, Converter & Installer

Rebuilt from scratch in pure Objective-C AppKit (`installer/MacFO4Installer.m`, `installer/F4TaskRunner.{h,m}`, `tools/download_progress.py`, `quick-install.sh`) following [`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth)'s single-window native macOS ergonomics:

- **Deterministic Single-Window Layout (`F4FlippedView`)**: Toolchain status card, 4-tab segmented source selector (`Local Files`, `Download from Steam`, `Download from GOG`, `BA2 & Mod Tools`), Base-Only / All / Custom DLC selection, Destination picker, 2-column Options box, progress bar, and `visibleFrame`-clamped collapsible Build Log.
- **In-App POSIX PTY Task Runner (`F4TaskRunner` + `tools/download_progress.py`)**: Runs `steamcmd` and `gogdl` inside a real POSIX PTY (`openpty`) with `NSActivityIdleSystemSleepDisabled` sleep prevention and child process tree teardown (`pkill -TERM -P`). Detects password, Steam Guard / 2FA, and Steam Mobile App prompts via `@@PROMPT` markers and streams user input from an `NSSecureTextField` straight to the PTY without ever spawning Terminal or logging credentials.
- **Structured Telemetry & Self-Updater**: Parses `@@STEP i/7`, `@@DL_PROGRESS pct msg`, `@@PROGRESS pct`, `@@DONE path`, and `@@ERROR msg`. Checks GitHub Releases (`installer-version.json` + `.sha256`), downloads updated DMGs with SHA-256 verification, mounts via `hdiutil attach -nobrowse`, verifies `codesign --verify --deep --strict`, atomically swaps the `.app` bundle, and supports headless `--self-update-test`.

## 2. Compiling `momusdigital/f4_decomp` Natively to Apple Silicon (`arm64`)

`f4_decomp` matches 273,058 of 273,101 functions (99.98% of code bytes) of *Fallout 4* PC `1.10.163` in MSVC 2012 x64 C++. Our two-stage LLVM IR retargeter (`tools/f4_compile.py` + `tools/f4_ir_retarget.py`) preserves Win64 LLP64 struct layouts, `wchar_t == 2`, Microsoft C++ vtables, and 206 SSE/DirectXMath/interlocked intrinsics lowered to ARM64 NEON vectors:

- **Compiler Closure & Direct PE Addressing (`v0.5.0`)**:
  - **1,082 / 1,082 sampled units (`--every 25`): 100.0% pass rate, 0 IR errors, 0 linker errors.**
  - **Direct Live PE `.rdata`/`.data`/`.bss` Addressing (`g_f4_pe_base + rva`)**: Maps `Fallout4.exe` (`1.10.163` Steam & GOG) at Win64 image base `0x140000000` (`mmap` hint), rewrites every non-TLS `f4dat_*` / `__ImageBase` access inside function bodies to live PE memory, preserves Mach-O `_Thread_local` `.tls` slots (`f4tls_*`), strips premature `@llvm.global_ctors` so static constructors execute via `_initterm` inside `__tmainCRTStartup`, and promotes anonymous-namespace `?A0x` `f4fn_*` exports to `weak_odr`.
  - **Chunked ARM64 Archiving & Boot-Closure Bring-Up (`tools/build.py`, `tools/f4_compile.py`, `runtime/src/f4_win32_user.c`)**: Packs arbitrarily many `.o` files (up to all 27,045 units) into `libf4_decomp_arm64.a` without hitting macOS `ARG_MAX`. Default `1,000`-unit `WinMain` boot closure seeds `CRTStartup`, `WinMain`/`InitGame`, `MemoryManager`/`BSSmallBlockAllocator`/`BSStringPool`/`BSResource`, `BSGraphics`/`DXGI`/`D3D11`, and `INISettingCollection`, backed by 100+ native Win32 User32/GDI/Registry/INI/FS/CRT shims and full DXGI `IDXGIFactory`/`IDXGIAdapter`/`IDXGIOutput` COM vtables.
  - **Metal 3 Boot Diagnostics HUD & Signal-to-EH Fault Recovery (`macos/F4App.m`, `runtime/src/f4_eh_unwind.c`)**: Immediately renders a live Metal 3 dark slate frame + Pip-Boy Boot HUD showing verified PE/vtable/IAT/native-fn stats (auto-hiding on first `IDXGISwapChain::Present` frame) and unwinds `SIGSEGV`/`SIGBUS`/`SIGILL` + `_CxxThrowException` (`0xE06D7363`) cleanly with exact `Fallout4.exe` VA diagnostics.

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
