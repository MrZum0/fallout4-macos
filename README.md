# MacFO4 — Native Apple Silicon macOS Port of Fallout 4 (Base Game & Optional DLCs)

> **Native `arm64` Apple Silicon Port Toolchain, MacBeth-Inspired AppKit Downloader/Installer/Converter, Rust Performance Core, Metal 3 + MetalFX Renderer, AVFoundation Bink2 Video, Havok High-FPS Frame Pacer, CoreAudio XAudio2 & ARM64 F4SE Host**
>
> **Zero copyrighted Bethesda / ZeniMax / Microsoft game binaries, assets, or DLC files are included or distributed.** You must provide your own legally owned PC copy of *Fallout 4* (Steam AppID `377160` or GOG `1998527297` — **Base Game Only** or with any combination of optional DLCs).

> [!NOTE]
> **AI Development Disclaimer:** Large portions of this repository — including the C/Objective-C macOS runtime shims, Rust core modules, build/retargeting tooling, AppKit installer, tests, and documentation — were generated or written with AI assistance. This project is experimental and provided as-is; please review code carefully before running it on your machine and report any bugs or edge cases via GitHub Issues.

**MacFO4** brings **Fallout 4** — whether **Base Game Only (`Fallout4.esm`, zero DLCs required)** or with **any subset up to all 6 official DLCs** (*Automatron*, *Wasteland Workshop*, *Far Harbor*, *Contraptions Workshop*, *Vault-Tec Workshop*, *Nuka-World*, plus optional *High Resolution Texture Pack* & Next-Gen Creation Club plugins) — natively to **Apple Silicon Macs (M1–M6, macOS 14+)**, combining:

- **[`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth)** installer & macOS runtime architecture — rebuilt from scratch as a pure native AppKit **`MacFO4 Installer.app` / `.dmg`** featuring:
  - Live **Build Toolchain Inspector** (`Apple CLT`, `Rust cargo`, `Homebrew/MacPorts`, `steamcmd`, `ffmpeg`) with 1-click install.
  - **4 Source & Utility Tabs**: `Local Files` (drag-and-drop folder / `.app` / GOG `setup_*.exe`, async auto-scan, Base-Only / All / Custom DLC selector), **`Download from Steam`** (100% in-app POSIX PTY SteamCMD with secure `NSSecureTextField` Password & Steam Guard bar — zero Terminal popups, credentials never logged), **`Download from GOG`** (2-step browser OAuth + `on_login_success` paste), and **`BA2 & Mod Tools`** (drag-and-drop Next-Gen BA2 v7/v8 → v1 converter, MO2 profile import, FOMOD inspector).
  - Live `@@STEP` / `@@DL_PROGRESS` / `@@PROMPT` / `@@DONE` telemetry, `visibleFrame`-clamped collapsible Build Log, GitHub `main` repo sync, and **SHA-256 verified DMG Self-Updater** (`Check for Updates…` + `--self-update-test`).
  - **Unified Havok High-FPS Frame Pacer** (60 Hz & 120 Hz ProMotion dynamic `fMaxTime` + delta clamping), **Apple Silicon `AVFoundation` Bink2 video decoding**, and **Steamworks ARM64 bridge + Steam Overlay + `macfo4_proton` Steam Play Auto-Cloud**.
- **[`momusdigital/f4_decomp`](https://github.com/momusdigital/f4_decomp)** (99.98% byte-matched C++ decompilation of *Fallout 4* PC `1.10.163`) compiled natively to `arm64-apple-macos14.0` Mach-O (**26,547 / 27,045 full-tree units compiled — 98.16% pass rate — exporting 261,040 native ARM64 functions**, **159,555 live PE `.rdata` vtables patched**, and **335 PE IAT imports resolved**, with zero linker errors), featuring **Win64 MSVC `sret` ABI retargeting**, **SHA-1 disambiguated LLVM IR symbols (zero `.cold.1` collisions)**, **anonymous-namespace (`?A0x<hash>` → `?A0x`) symbol/vtable normalization**, **`DYLD_INSERT_LIBRARIES`-safe Mach-O `&_mh_execute_header` zero-JIT ARM64 multiple-inheritance `this`-adjuster thunk synthesis (RTTI, No-RTTI `/GR-`, and Win64 leaf-function adjusters)**, **87+ zero-overhead ARM64 tail-branch CRT/libm/D3D11/DXGI IAT thunks**, **direct contiguous live PE `.rdata`/`.data`/`.bss` addressing (`g_f4_pe_base + rva` at `0x140000000`)**, **4 KB Mach-O `_Thread_local` TLS slots**, **O(N) single-pass `libtool -static` archiving**, **cross-ABI MSVC C++ EH + `sigaltstack` POSIX signal-to-SEH fault recovery**, and a **live Metal 3 Pip-Boy Boot Diagnostics HUD**.
  - *Honest bring-up status (`v0.8.1`):* Verified live on Apple Silicon Metal 3 GPU against `Fallout4.exe` (`1.10.163`) with **0 main-thread faults** (including when launched via Steam with `DYLD_INSERT_LIBRARIES=gameoverlayrenderer.dylib`) executing **`__tmainCRTStartup` → `18,149` native Fallout 4 static C++ constructors (`_initterm`, 0 faults) → `WinMain` → `InitGame` → `Fallout4.ccc` → Havok 2014.1 init → `RegisterClassA` / `CreateWindowExA` → Metal 3 D3D11 SwapChain (`Frame 1 Presented`) → `Shaders011.fxp` lazy Metal 3 shader pipeline (~2s) → `BSAudioManager` (XAudio2 2.7 COM → live CoreAudio 48 kHz stereo) → Scaleform GFx 4.3 (`FontConfig.txt`, `fonts_en.swf`, `fonts_console.swf`, `DrawTextManager`) → 100% `FaderMenu.swf` & `LoadingMenu.swf` (full AS3 VM boot, ABC bytecode execution, shared library imports, `StyledText`, `FontManager` & render capture) → `ButtonBarMenu.swf` → Animation `ClipGeneratorData` + `BSPathing` + `IOManager`/`ResourceDBA` (0 faults) + `TESDataHandler` (`Fallout4.esm`) + full Havok 2014.1 `bhkWorldM`/`hknpBSWorld`/`FOCollisionListener`/`NavMeshObstacleManager` physics world construction + full Havok `bhkStream::LoadBinary` / `hkSerializeUtil::load` / `hkDataObjectToNative` / `Copier::deepCopyToNative` / `bhkNPCollisionObject` `.nif` physics deserialization** → main thread cleanly waiting in `FUN_140cbcea0` (`WaitForSingleObjectEx`) for background init jobs. Active next frontier (isolated cleanly in background worker threads): AS3 `ButtonBarMenu` `BSButtonHintData` `op_initabsslot` (`0x1420d2c70`) and `NiStream::LoadTopLevelObjects` (`0x141bbb300`). `MacFO4 Installer.app` offers both the fast boot-closure build (~35s) and a 1-click **"Full 27,045-unit ARM64 build (`--decomp-full`)"** toggle. Full playable 3D scene/gameplay bring-up continues in upcoming releases.
- **[`julianthomas04/OpenFO4`](https://github.com/julianthomas04/OpenFO4)** architecture for **Rust-accelerated engine subsystems (`libf4_rust_core`)**:
  - **Zero-Copy BA2 Archive Engine (v1 + Next-Gen v7/v8)** with parallel decompression & lossless v7/v8 → v1 compatibility.
  - **Bounded Concurrent LRU `SharedCache`** with `OnceLock` single-flight deduplication + **Sharded 16-Byte Slab Allocator**.
  - **50+ Opcode Direct3D 11 DXBC SM4/SM5 → Metal Shading Language (MSL 3.0) Compiler** driving our **Metal 3 D3D11 Immediate & Deferred Renderer**, **2-Target Deferred PBR MRT G-Buffer + Depth**, **Live GPU Apple `MTLFXSpatialScaler`**, and Compute UAVs — verified live on Apple Silicon GPU.
  - **COM-ABI CoreAudio `IXAudio2` / `X3DAudio`** engine with real-time Rust 3D stereo spatial mixing, **TES4 Optional-DLC Dependency Resolver** (missing-master guard), and **Native ARM64 F4SE 0.6.23 Plugin Host** (`Data/F4SE/Plugins/*.dylib`).

---

## Quick Start

### Option 1 — Native AppKit Downloader, Converter & Installer (Recommended)
1. Download **`MacFO4-Installer.dmg`** from [GitHub Releases](../../releases/latest).
2. Open the DMG and drag **`MacFO4 Installer.app`** to `/Applications`.
3. Because the app is ad-hoc signed, clear quarantine on first launch:
   ```bash
   xattr -cr "/Applications/MacFO4 Installer.app"
   ```
4. Launch **MacFO4 Installer** (native AppKit downloader/installer/converter modeled after [`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth)):
   - **Build Toolchain**: Verifies Apple Command Line Tools, Rust (`cargo`), Homebrew/MacPorts, `steamcmd`, and `ffmpeg` with 1-click install.
   - **Local Files**: Drag-and-drop your Fallout 4 folder, existing `Fallout 4.app`, or GOG `setup_fallout_4*.exe`, or pick from auto-detected installs; choose **Base Game Only (No DLCs)**, **All Detected DLCs**, or **Custom DLC Selection**.
   - **Download from Steam**: Enter your Steam username, select Base Only / All / Custom DLCs and language, and click **Install Fallout 4** — SteamCMD runs inside a hidden POSIX PTY and prompts for your password / Steam Guard / Mobile approval directly in the window's secure input bar.
   - **Download from GOG**: Click **Sign in with GOG in Browser**, paste the `on_login_success` URL, and install Fallout 4 GOTY (`1.10.163`) via SHA-256 verified `gogdl`.
   - **BA2 & Mod Tools**: Drag-and-drop any Next-Gen `.ba2` (v7/v8) or `Data/` folder for lossless v1 conversion, import Mod Organizer 2 profiles, or inspect FOMOD installers.
   - **Auto-Updates**: Use **MacFO4 Installer → Check for Updates…** to download and verify the latest release DMG via SHA-256.

### Option 2 — Terminal Script
```bash
# Base Game Only (zero DLCs required — skips all 6 DLCs):
./quick-install.sh --base-only "/path/to/Fallout 4"

# Custom subset of DLCs (e.g., Base Game + Automatron + Far Harbor only):
./quick-install.sh --dlcs automatron,far_harbor "/path/to/Fallout 4"

# Download Base Game Only (1.10.163) via SteamCMD with live PTY progress bar:
./quick-install.sh --download-steam --base-only --steam-cloud

# Compile all 27,045 f4_decomp units instead of the fast 1,000-unit WinMain boot closure:
./quick-install.sh --decomp-full "/path/to/Fallout 4"

# Download Base Game + All Owned DLCs via SteamCMD or GOG GOTY:
./quick-install.sh --download-steam --steam-cloud
./quick-install.sh --download-gog
```

The standalone bundle is installed to **`~/Applications/Fallout 4.app`**.

---

## Base Game & Optional DLC Support (0 to 6 DLCs)

**No DLCs are required.** MacFO4 works with `Fallout4.esm` alone, any subset of official DLCs, or the full GOTY edition. When running without certain DLCs, our Rust TES4 plugin resolver automatically skips any mod whose `MAST` header requires an omitted DLC, and `f4_steam.c` syncs `ISteamApps::BIsDlcInstalled` to your chosen `DLCList.txt` policy.

| Content | Plugin | Steam AppID | Requirement |
|---|---|---|---|
| Fallout 4 (Base Game) | `Fallout4.esm` | `377160` | **Required** (`1.10.163` + Next-Gen BA2 compat) |
| Automatron | `DLCRobot.esm` | `435870` | Optional (`--dlcs automatron`) |
| Wasteland Workshop | `DLCworkshop01.esm` | `435880` | Optional (`--dlcs wasteland_workshop`) |
| Far Harbor | `DLCCoast.esm` | `435881` | Optional (`--dlcs far_harbor`) |
| Contraptions Workshop | `DLCworkshop02.esm` | `480630` | Optional (`--dlcs contraptions`) |
| Vault-Tec Workshop | `DLCworkshop03.esm` | `480631` | Optional (`--dlcs vault_tec`) |
| Nuka-World | `DLCNukaWorld.esm` | `490650` | Optional (`--dlcs nuka_world`) |
| High Resolution Texture Pack | `DLCUltraHighResolution.esm` | `540810` | Optional (`--dlcs high_res`) |
| Next-Gen Creation Club | `cc*.esl` | — | Optional (`--no-creation-club` to disable) |

---

## Building & Testing from Source

Requirements: Apple Silicon Mac (macOS 14+), Xcode Command Line Tools (`clang`), Rust (`cargo`), Python 3.9+.

```bash
# Run all 5 verification stages (Rust 8/8 tests, PE + .rdata + EH/SEH + ARM64 F4SE +
# Havok Frame Pacer + COM XAudio2 + Bink2/AVFoundation + Live Metal 3 Deferred Draw,
# 2-Target PBR MRT G-Buffer, Live GPU MetalFX Spatial Scaler & Compute, Steam Play +
# MO2 + FOMOD + PTY Downloader, Fallout 4.app --self-test, and MacFO4 Installer.app build):
bash tests/run_all_tests.sh
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for full details on the 100% sampled-sweep Clang MSVC-ARM64 LLVM IR retargeter, MacBeth-inspired AppKit installer & PTY downloader, PE `.reloc`/`.rdata` binder, EH/SEH unwind runtime, Rust core, Metal 3 + MetalFX renderer, AVFoundation Bink2 bridge, Havok Frame Pacer, COM CoreAudio XAudio2 engine, and ARM64 F4SE host.

---

## Legal & Licenses
- Original MacFO4 port source code is licensed under the [MIT License](LICENSE).
- Reference projects: [`momusdigital/f4_decomp`](https://github.com/momusdigital/f4_decomp) (CC0-1.0), [`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth) (GPL-3.0), [`julianthomas04/OpenFO4`](https://github.com/julianthomas04/OpenFO4) (Apache-2.0).
- *Fallout*, *Fallout 4*, *Bethesda*, and *ZeniMax* are trademarks of ZeniMax Media Inc. / Microsoft. This project is unaffiliated with and not endorsed by Bethesda Softworks, ZeniMax Media, Valve, or Apple.
