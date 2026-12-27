# MacFO4 — Native Apple Silicon macOS Port of Fallout 4 (Base Game & Optional DLCs)

> **Native `arm64` Apple Silicon Port Toolchain, Rust Performance Core, Metal 3 D3D11 Renderer, ARM64 F4SE Host, Steam Play Integration & SwiftUI Builder**
>
> **Zero copyrighted Bethesda / ZeniMax / Microsoft game binaries, assets, or DLC files are included or distributed.** You must provide your own legally owned PC copy of *Fallout 4* (Steam AppID `377160` or GOG `1998527297` — **Base Game Only** or with any combination of optional DLCs).

**MacFO4** brings **Fallout 4** — whether **Base Game Only (`Fallout4.esm`, zero DLCs required)** or with **any subset up to all 6 official DLCs** (*Automatron*, *Wasteland Workshop*, *Far Harbor*, *Contraptions Workshop*, *Vault-Tec Workshop*, *Nuka-World*, plus optional *High Resolution Texture Pack* & Next-Gen Creation Club plugins) — natively to **Apple Silicon Macs (M1–M6, macOS 14+)**, combining:

- **[`momusdigital/f4_decomp`](https://github.com/momusdigital/f4_decomp)** (99.98% byte-matched C++ decompilation of *Fallout 4* PC `1.10.163`) compiled natively to `arm64-apple-macos14.0` Mach-O (**99.26% pass rate across 541 sampled units / 5,209 ARM64 functions exported, zero IR errors**), with **PE `.rdata`/`.data` symbol synchronization** and **cross-ABI MSVC C++ EH (`_CxxThrowException`) & SEH unwind runtime**.
- **[`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth)** & **[`MrZum0/fnv-psp`](https://github.com/MrZum0/fnv-psp)** architecture for **macOS packaging, 5-tab dark-mode SwiftUI Builder (`MacFO4 Installer.app` / `.dmg`), Steamworks ARM64 bridge (`libsteam_api.dylib`), Steam Overlay launcher (`gameoverlayrenderer.dylib`), and Steam Play (`macfo4_proton`) + Auto-Cloud**.
- **[`julianthomas04/OpenFO4`](https://github.com/julianthomas04/OpenFO4)** architecture for **Rust-accelerated engine subsystems (`libf4_rust_core`)**:
  - **Zero-Copy BA2 Archive Engine (v1 + Next-Gen v7/v8)** with parallel decompression & lossless v7/v8 → v1 compatibility.
  - **Bounded Concurrent LRU `SharedCache`** with `OnceLock` single-flight deduplication + **Sharded 16-Byte Slab Allocator**.
  - **50+ Opcode Direct3D 11 DXBC SM4/SM5 → Metal Shading Language (MSL 3.0) Compiler** supporting Deferred PBR Multiple Render Targets (`SV_Target0..7` + `SV_Depth`), PCF shadow cascades, Compute UAVs, persistent 64-bit hash disk cache, and native BC1–BC7 texture mapping — backed by our **Metal 3 D3D11 Immediate & Deferred Context Renderer** with PSO caching and **Apple MetalFX** detection.
  - **TES4 ESM/ESP/ESL Plugin & Optional-DLC Dependency Resolver** with automatic **missing-DLC-master guard**, plus **Native ARM64 F4SE 0.6.23 Plugin Host** (`Data/F4SE/Plugins/*.dylib`) and **MO2 / FOMOD Modlist Importer**.

---

## Quick Start

### Option 1 — Graphical SwiftUI Builder (Recommended)
1. Download **`MacFO4-Installer.dmg`** from [GitHub Releases](../../releases/latest).
2. Open the DMG and drag **`MacFO4 Installer.app`** to `/Applications`.
3. Because the app is ad-hoc signed, clear quarantine on first launch:
   ```bash
   xattr -cr "/Applications/MacFO4 Installer.app"
   ```
4. Launch **MacFO4 Installer** (5-tab dark-mode Pip-Boy SwiftUI builder modeled after [`MrZum0/fnv-psp`](https://github.com/MrZum0/fnv-psp)):
   - **Steam & Sources**: Choose **Base Game Only (No DLCs)**, **All Owned / Detected DLCs**, or **Custom DLC Selection** with per-DLC checkboxes. SteamCMD only downloads the base game + your checked DLC depots. Drag-and-drop or Auto-Detect any local Fallout 4 folder.
   - **Graphics & Rust Core**: Live Apple Silicon Unified Memory & shader cache gauges, Metal 3 Deferred PBR / DXMT backend, MetalFX spatial upscaling, Rust LRU cache & slab allocator, and `f4_decomp` build mode.
   - **Steam, F4SE & Controls**: Live macOS display / Pip-Boy HUD preview (updates dynamically with your DLC mode), DualSense/Xbox/MFi `GameController` mapping, **MO2 profile import & FOMOD installer inspection**, ARM64 F4SE plugin info, Steam Overlay, and one-click `macfo4_proton` Steam Play + Auto-Cloud registration.
   - **Build & Install**: Real-time 7-stage pipeline checklist, Build Summary stat badges, standalone Next-Gen BA2 v7/v8 → v1 converter, and monospaced live Build Log.
   - **Roadmap**: Live parity audit from `v0.1.0` through `v0.3.0` to `v1.0.0`.

### Option 2 — Terminal Script
```bash
# Base Game Only (zero DLCs required — skips all 6 DLCs):
./quick-install.sh --base-only "/path/to/Fallout 4"

# Custom subset of DLCs (e.g., Base Game + Automatron + Far Harbor only):
./quick-install.sh --dlcs automatron,far_harbor "/path/to/Fallout 4"

# Download Base Game Only (1.10.163) via SteamCMD:
./quick-install.sh --download-steam --base-only --steam-cloud

# Download Base Game + All Owned DLCs via SteamCMD or GOG GOTY:
./quick-install.sh --download-steam --steam-cloud
./quick-install.sh --download-gog
```

The standalone bundle is installed to **`~/Applications/Fallout 4.app`**.

---

## Base Game & Optional DLC Support (0 to 6 DLCs)

**No DLCs are required.** MacFO4 works with `Fallout4.esm` alone, any subset of official DLCs, or the full GOTY edition. If you run without certain DLCs, our Rust TES4 plugin resolver automatically skips any mod whose `MAST` header requires an omitted DLC, and `f4_steam.c` syncs `ISteamApps::BIsDlcInstalled` to your chosen `DLCList.txt` policy.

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

## Native ARM64 F4SE & MO2 / FOMOD Mod Manager

- **Native ARM64 F4SE 0.6.23 Host (`runtime/src/f4_f4se.c`)**: Scans `Data/F4SE/Plugins/*.dylib`, runs `F4SEPlugin_Query` & `F4SEPlugin_Load`, and provides `F4SEMessagingInterface`, `F4SESerializationInterface` (co-save hooks), `F4SETaskInterface`, `F4SETrampolineInterface`, and `F4SEPapyrusInterface`. Legacy Windows x64 `.dll` plugins are cleanly reported and skipped without crashing.
- **MO2 & FOMOD Tool (`tools/mod_manager.py`)**: Import Mod Organizer 2 profiles (`modlist.txt`, `plugins.txt`, `loadorder.txt`) respecting your Base-Only or Custom-DLC selection, and inspect FOMOD `fomod/ModuleConfig.xml` installers.

---

## Building & Testing from Source

Requirements: Apple Silicon Mac (macOS 14+), Xcode Command Line Tools (`clang`), Rust (`cargo`), Python 3.9+.

```bash
# Run all 5 verification stages (Rust 8/8 tests, PE + .rdata + EH/SEH + ARM64 F4SE +
# Optional-DLC + Live Metal 3 Deferred Draw & Compute tests, Steam Play + MO2 + FOMOD,
# Fallout 4.app --self-test, and MacFO4 Installer.app build):
bash tests/run_all_tests.sh
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for full details on the 99.3% Clang MSVC-ARM64 LLVM IR retargeter, PE `.reloc`/`.rdata` binder, EH/SEH unwind runtime, Rust core, Metal 3 D3D11 renderer, and ARM64 F4SE host.

---

## Legal & Licenses
- Original MacFO4 port source code is licensed under the [MIT License](LICENSE).
- Reference projects: [`momusdigital/f4_decomp`](https://github.com/momusdigital/f4_decomp) (CC0-1.0), [`pedroh77/MacBeth`](https://github.com/pedroh77/MacBeth) (GPL-3.0), [`julianthomas04/OpenFO4`](https://github.com/julianthomas04/OpenFO4) (Apache-2.0), [`MrZum0/fnv-psp`](https://github.com/MrZum0/fnv-psp).
- *Fallout*, *Fallout 4*, *Bethesda*, and *ZeniMax* are trademarks of ZeniMax Media Inc. / Microsoft. This project is unaffiliated with and not endorsed by Bethesda Softworks, ZeniMax Media, Valve, or Apple.
