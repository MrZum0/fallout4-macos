# MacFO4 — Native Apple Silicon macOS Port of Fallout 4 & All 6 Official DLCs

> **Native `arm64` Apple Silicon Port Toolchain, Rust Performance Core, Metal D3D11 Renderer, Steam Play Integration & GUI Installer**
>
> **Zero copyrighted Bethesda / ZeniMax / Microsoft game binaries, assets, or DLC files are included or distributed.** You must provide your own legally owned PC copy of *Fallout 4* (Steam AppID `377160` or GOG GOTY `1998527297`).

**MacFO4** brings **Fallout 4** and **all 6 official DLCs** (*Automatron*, *Wasteland Workshop*, *Far Harbor*, *Contraptions Workshop*, *Vault-Tec Workshop*, *Nuka-World*, plus optional *High Resolution Texture Pack* & Next-Gen Creation Club plugins) natively to **Apple Silicon Macs (M1/M2/M3/M4+, macOS 14+)** — combining:

- **[`momusdigital/f4_decomp`](https://github.com/momusdigital/f4_decomp)** (99.98% byte-matched C++ decompilation of *Fallout 4* PC `1.10.163`) compiled directly to native `arm64-apple-macos14.0` Mach-O via our **Clang MSVC-ARM64 LLVM IR retargeter** (preserving exact LLP64 `sizeof(long)==4`, `sizeof(wchar_t)==2`, and Microsoft C++ vtable ABI while lowering SSE/SSE2/SSSE3/SSE4 intrinsics to ARM64 NEON).
- **[`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth)** architecture for **macOS packaging, native GUI installer (`MacFO4 Installer.app` / `.dmg`), Steamworks ARM64 bridge (`libsteam_api.dylib`), Steam Overlay launcher (`gameoverlayrenderer.dylib`), and Steam Play compatibility tool (`macfo4_proton`)** with native **Steam Auto-Cloud** save syncing.
- **[`julianthomas04/OpenFO4`](https://github.com/julianthomas04/OpenFO4)** architecture for **Rust-accelerated engine subsystems (`libf4_rust_core`)**:
  - **Zero-Copy BA2 Archive Engine (v1 + Next-Gen v7/v8)** with parallel decompression & lossless v7/v8 → v1 compatibility so Next-Gen Steam installs and DLC/Creation Club archives load seamlessly.
  - **Bounded Concurrent LRU `SharedCache`** with `OnceLock` single-flight deduplication.
  - **Lock-Free / Sharded Slab Allocator** replacing Creation Engine's contended heap allocations.
  - **Direct3D 11 DXBC SM4/SM5 → Metal Shading Language (MSL 3.0) Translator** with persistent 64-bit hash disk shader cache + native Apple Silicon BC1–BC7 texture mapping.
  - **TES4 ESM/ESP/ESL Plugin & All-6-DLC Dependency Resolver** + Fallout 4 `.fos` savegame inspector + 3D spatial audio mixer.

---

## Quick Start

### Option 1 — Graphical Installer (Recommended — Native SwiftUI Builder)
1. Download **`MacFO4-Installer.dmg`** from [GitHub Releases](../../releases/latest).
2. Open the DMG and drag **`MacFO4 Installer.app`** to `/Applications`.
3. Because the app is ad-hoc signed, clear quarantine on first launch:
   ```bash
   xattr -cr "/Applications/MacFO4 Installer.app"
   ```
4. Launch **MacFO4 Installer** (5-tab dark-mode Pip-Boy SwiftUI builder modeled after [`MrZum0/fnv-psp`](https://github.com/MrZum0/fnv-psp)):
   - **Steam & Sources**: Launch interactive SteamCMD (`1.10.163` + all 6 DLC depots) or GOG GOTY (`gogdl`), or drag-and-drop / Auto-Detect a local Fallout 4 folder with live All-6-DLC & BA2 v7/v8 scanning.
   - **Graphics & Rust Core**: Tune Apple Silicon Unified Memory & shader cache gauges, Metal 3 / DXMT backend, MetalFX spatial upscaling, Rust LRU cache & slab allocator, and `f4_decomp` build mode.
   - **Steam & Controls**: Live macOS display / Pip-Boy HUD theme preview, DualSense/Xbox/MFi `GameController` mapping, Steam Overlay (`gameoverlayrenderer.dylib`), and one-click `macfo4_proton` Steam Play + Auto-Cloud registration.
   - **Build & Install**: Real-time 7-stage pipeline checklist, Build Summary stat badges, standalone Next-Gen BA2 v7/v8 → v1 converter, and monospaced live Build Log.
   - **Roadmap**: Live parity audit from `v0.2.0` to `v1.0.0`.

### Option 2 — Terminal Script
```bash
# Auto-detect local Fallout 4 install (or pass a folder path)
./quick-install.sh "/path/to/Fallout 4"

# Or download Fallout 4 PC 1.10.163 + all owned DLC depots directly from Steam:
./quick-install.sh --download-steam --steam-cloud

# Or download DRM-free Fallout 4 GOTY (1.10.163 + all 6 DLCs) from GOG:
./quick-install.sh --download-gog
```

The standalone bundle is installed to **`~/Applications/Fallout 4.app`**.

---

## Official DLC Support (Base + All 6 DLCs + High-Res + Creation Club)

| Content | Plugin | Steam AppID | Status |
|---|---|---|---|
| Fallout 4 (Base Game) | `Fallout4.esm` | `377160` | Supported (`1.10.163` + Next-Gen BA2 compat) |
| Automatron | `DLCRobot.esm` | `435870` | Supported (Steam/GOG + SteamApps proxy) |
| Wasteland Workshop | `DLCworkshop01.esm` | `435880` | Supported |
| Far Harbor | `DLCCoast.esm` | `435881` | Supported |
| Contraptions Workshop | `DLCworkshop02.esm` | `480630` | Supported |
| Vault-Tec Workshop | `DLCworkshop03.esm` | `480631` | Supported |
| Nuka-World | `DLCNukaWorld.esm` | `490650` | Supported |
| High Resolution Texture Pack | `DLCUltraHighResolution.esm` | `540810` | Optional (native Metal BC7) |
| Next-Gen Creation Club | `cc*.esl` | — | Auto-detected + BA2 v7/v8 compat |

---

## Steam Integration (`macfo4_proton` + Steam Overlay + Auto-Cloud)

Modeled directly after `pedroh77/MacBeth`:
- **Steam Overlay & IPC (`F4SteamLauncher`)**: Starts Mac Steam silently if installed, configures `SteamAppId=377160` / `SteamGameId=377160` / `SteamOverlayGameId=377160`, injects Valve's `gameoverlayrenderer.dylib`, and `execv`s the native `arm64` `Fallout4` binary.
- **Steamworks ARM64 Bridge (`runtime/src/f4_steam.c`)**: Loads Valve's ARM64 `libsteam_api.dylib` (falling back cleanly to offline mode when absent) and implements all 10 `f4_decomp` Steamworks imports (`SteamAPI_Init`, `SteamAPI_RunCallbacks`, `SteamUser`, `SteamFriends`, `SteamUserStats`, `SteamApps`, etc.), forwarding `ISteamApps::BIsDlcInstalled` to both Steamworks and our Rust DLC scanner.
- **Steam Play (`tools/steam_play.py`)**: Registers `macfo4_proton` in `~/Library/Application Support/Steam/compatibilitytools.d/macfo4_proton` and symlinks `Saves` into `steamapps/compatdata/377160/pfx/drive_c/users/steamuser/My Documents/My Games/Fallout4/Saves` for native Steam Auto-Cloud synchronization.

---

## Building & Testing from Source

Requirements: Apple Silicon Mac (macOS 14+), Xcode Command Line Tools (`clang`), Rust (`cargo`), Python 3.9+.

```bash
# Run all 5 verification stages (Rust tests, native PE/VFS/Steam/Live Metal GPU tests,
# Steam Play tool tests, Fallout 4.app --self-test, and MacFO4-Installer.dmg build):
bash tests/run_all_tests.sh
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for full details on the Clang MSVC-ARM64 LLVM IR retargeter, PE `.reloc` vtable binder, Rust acceleration core, and Metal D3D11 pipeline.

---

## Legal & Licenses
- Original MacFO4 port source code is licensed under the [MIT License](LICENSE).
- Reference projects: [`momusdigital/f4_decomp`](https://github.com/momusdigital/f4_decomp) (CC0-1.0), [`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth) (GPL-3.0), [`julianthomas04/OpenFO4`](https://github.com/julianthomas04/OpenFO4) (Apache-2.0).
- *Fallout*, *Fallout 4*, *Bethesda*, and *ZeniMax* are trademarks of ZeniMax Media Inc. / Microsoft. This project is unaffiliated with and not endorsed by Bethesda Softworks, ZeniMax Media, Valve, or Apple.
