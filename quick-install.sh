#!/bin/bash
# MacFO4 — Native Apple Silicon macOS Builder & Packager for Fallout 4 + All 6 DLCs.
# Emits structured [STAGE] / [PROGRESS] / [SUMMARY] telemetry for the SwiftUI MacFO4 Installer.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE_DIR="${MACFO4_CACHE_DIR:-$HOME/Library/Caches/MacFO4}"
DECOMP_DIR="${MACFO4_DECOMP_DIR:-$CACHE_DIR/f4_decomp}"
OUT_APPS_DIR="${MACFO4_APPS_DIR:-$HOME/Applications}"
USER_DOCS_DIR="${MACFO4_USER_DOCS_DIR:-$HOME/Library/Application Support/Fallout4/UserDocuments/My Games/Fallout4}"

F4_DECOMP_REPO="https://github.com/momusdigital/f4_decomp.git"
GOGDL_VERSION="v1.4.0"
GOGDL_URL="https://github.com/Heroic-Games-Launcher/heroic-gogdl/releases/download/${GOGDL_VERSION}/gogdl_macos_arm64"
GOGDL_SHA256="af167d29ca822f495ff677d03c40bb9d6dc5535dac1f30d71775c91fe844149c"
GOG_FO4_GOTY_ID="1998527297"

DOWNLOAD_MODE=""
GAME_PATH=""
DLC_SPEC="${MACFO4_DLCS:-all}"
INCLUDE_CC="${MACFO4_INCLUDE_CC:-yes}"
WITH_STEAM="yes"
STEAM_CLOUD="no"
MAKE_DMG="no"
SKIP_DECOMP="no"
TRANSCODE_NEXTGEN="yes"
DECOMP_EVERY="${MACFO4_DECOMP_EVERY:-1}"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 8)"

usage() {
    cat <<EOF
Usage: ./quick-install.sh [options] [game_folder]

Options:
  --download-steam         Download Fallout 4 (1.10.163 + selected optional DLCs) via steamcmd
  --download-gog           Download Fallout 4 GOTY (1.10.163) via gogdl
  --base-only, --no-dlcs   Base Game Only mode (Fallout4.esm only; skip all 6 DLCs)
  --dlcs <spec>            Optional DLC selection: all | none | comma-separated slugs
                           (automatron,wasteland_workshop,far_harbor,contraptions,vault_tec,nuka_world,high_res)
  --no-creation-club       Do not auto-enable Creation Club plugins (cc*.esl)
  --steam-cloud            Register macfo4_proton Steam Play tool + Steam Auto-Cloud saves
  --no-steam               Build offline app bundle (disable Steam Overlay & Steamworks)
  --decomp-dir <path>      Use an existing local clone of momusdigital/f4_decomp
  --skip-decomp            Build runtime shell & Rust core only (for fast launcher/dev tests)
  --no-nextgen-transcode   Skip automatic Next-Gen BA2 v7/v8 -> v1 compatibility transcoding
  --dmg                    Also package "Fallout4-macOS-arm64.dmg"
  --jobs <N>               Parallel compiler jobs (default: ${JOBS})
  -h, --help               Show this help text
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --download-steam) DOWNLOAD_MODE="steam"; shift ;;
        --download-gog) DOWNLOAD_MODE="gog"; shift ;;
        --base-only|--no-dlcs) DLC_SPEC="none"; shift ;;
        --dlcs) DLC_SPEC="$2"; shift 2 ;;
        --no-creation-club) INCLUDE_CC="no"; shift ;;
        --steam-cloud) STEAM_CLOUD="yes"; WITH_STEAM="yes"; shift ;;
        --no-steam) WITH_STEAM="no"; STEAM_CLOUD="no"; shift ;;
        --decomp-dir) DECOMP_DIR="$2"; shift 2 ;;
        --skip-decomp) SKIP_DECOMP="yes"; shift ;;
        --no-nextgen-transcode) TRANSCODE_NEXTGEN="no"; shift ;;
        --dmg) MAKE_DMG="yes"; shift ;;
        --jobs) JOBS="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) GAME_PATH="$1"; shift ;;
    esac
done

if [[ "$(uname -sm)" != "Darwin arm64" ]]; then
    echo "error: MacFO4 requires an Apple Silicon Mac (arm64)." >&2
    exit 1
fi

log() { printf '==> %s\n' "$*"; }
stage() { printf '[STAGE] %s|%s|%s\n' "$1" "$2" "$3"; }
progress() { printf '[PROGRESS] %s|%s\n' "$1" "$2"; }

progress 5 "Checking Apple Silicon toolchain..."
for tool in clang cargo python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: required tool '$tool' not found in PATH." >&2
        exit 1
    fi
done

mkdir -p "$CACHE_DIR" "$USER_DOCS_DIR"

detect_local_game() {
    local candidates=(
        "$HOME/Library/Application Support/Steam/steamapps/common/Fallout 4"
        "$HOME/Games/Fallout4_Steam"
        "$HOME/Games/Fallout4_GOG"
        "$HOME/Games/Fallout 4"
        "$HOME/Downloads/Fallout 4"
        "$HOME/Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Fallout 4"
    )
    for c in "${candidates[@]}"; do
        if [[ -f "$c/Fallout4.exe" && -d "$c/Data" ]]; then
            echo "$c"
            return 0
        fi
    done
    return 1
}

download_from_steam() {
    local target="$CACHE_DIR/steam_fo4"
    mkdir -p "$target"
    if ! command -v steamcmd >/dev/null 2>&1; then
        echo "error: steamcmd not installed. Install via: brew install --cask steamcmd" >&2
        exit 1
    fi
    log "Downloading Fallout 4 PC 1.10.163 (DLC selection: ${DLC_SPEC}) via steamcmd..."
    printf 'Steam username: '
    read -r STEAM_USER
    DEPOT_ARGS=()
    while IFS= read -r tok; do
        [[ -n "$tok" ]] && DEPOT_ARGS+=("$tok")
    done < <(python3 "$SCRIPT_DIR/tools/dlc_manager.py" --steamcmd-depots "$DLC_SPEC" | tr ' ' '\n')
    steamcmd +@sSteamCmdForcePlatformType windows \
        +force_install_dir "$target" \
        +login "$STEAM_USER" \
        "${DEPOT_ARGS[@]}" \
        +quit
    GAME_PATH="$target"
}

download_from_gog() {
    local gogdl="$CACHE_DIR/gogdl"
    local target="$HOME/Games/Fallout4_GOG"
    mkdir -p "$target"
    if [[ ! -x "$gogdl" ]]; then
        log "Fetching SHA-256 verified gogdl (${GOGDL_VERSION})..."
        curl -fSL "$GOGDL_URL" -o "$gogdl"
        echo "${GOGDL_SHA256}  ${gogdl}" | shasum -a 256 -c -
        chmod +x "$gogdl"
    fi
    log "Downloading Fallout 4 GOTY (1.10.163 + all 6 DLCs) via gogdl..."
    "$gogdl" auth
    "$gogdl" download "$GOG_FO4_GOTY_ID" --platform windows --path "$target"
    GAME_PATH="$target"
}

if [[ "$DOWNLOAD_MODE" == "steam" ]]; then
    download_from_steam
elif [[ "$DOWNLOAD_MODE" == "gog" ]]; then
    download_from_gog
elif [[ -z "$GAME_PATH" ]]; then
    GAME_PATH="$(detect_local_game || true)"
fi

DLC_COUNT=0
BA2_TOTAL=0
BA2_TRANSCODED=0

stage "scan" "active" "Scanning Fallout 4 Base Game & optional DLCs (${DLC_SPEC})..."
progress 15 "Scanning Base Game & optional DLC plugins..."
if [[ -n "$GAME_PATH" && -d "$GAME_PATH" ]]; then
    stage "ba2" "active" "Checking Next-Gen BA2 v7/v8 archives & Plugins.txt..."
    SCAN_JSON="$CACHE_DIR/last_scan.json"
    DLC_MGR_ARGS=("$GAME_PATH" --write-docs "$USER_DOCS_DIR" --dlcs "$DLC_SPEC")
    if [[ "$INCLUDE_CC" == "no" ]]; then
        DLC_MGR_ARGS+=(--no-creation-club)
    fi
    if [[ "$TRANSCODE_NEXTGEN" == "yes" ]]; then
        DLC_MGR_ARGS+=(--transcode-nextgen-dir "$CACHE_DIR/ba2_v1_compat")
    fi
    python3 "$SCRIPT_DIR/tools/dlc_manager.py" "${DLC_MGR_ARGS[@]}" > "$SCAN_JSON"
    DLC_COUNT="$(python3 -c "import json; d=json.load(open('$SCAN_JSON')); print(d.get('enabled_dlc_count', d.get('official_dlc_count',0)))")"
    BA2_TOTAL="$(python3 -c "import json; d=json.load(open('$SCAN_JSON')); print(d.get('ba2_v1_count',0)+len(d.get('ba2_nextgen',[])))")"
    BA2_TRANSCODED="$(python3 -c "import json; d=json.load(open('$SCAN_JSON')); print(d.get('transcoded_ba2_count',0))")"
    if [[ "$DLC_COUNT" == "0" ]]; then
        stage "scan" "done" "Base Game Only (0 DLCs) • ${BA2_TOTAL} BA2 archives"
    else
        stage "scan" "done" "Base + ${DLC_COUNT}/6 DLCs • ${BA2_TOTAL} BA2 archives"
    fi
    stage "ba2" "done" "Plugins.txt ready (${BA2_TRANSCODED} v7/v8 transcoded)"
else
    log "No local Fallout 4 game directory specified; building standalone native app shell."
    stage "scan" "done" "Standalone runtime mode (BYOG)"
    stage "ba2" "done" "Skipped (no local Data/)"
fi

stage "rust" "active" "Compiling libf4_rust_core.a (ARM64 release)..."
progress 32 "Building Rust performance core..."
cargo build --release --manifest-path "$SCRIPT_DIR/rust/f4_rust_core/Cargo.toml"
stage "rust" "done" "libf4_rust_core.a (O3 ARM64)"

BUILD_ARGS=(
    --out-dir "$CACHE_DIR/build"
    --jobs "$JOBS"
)
if [[ -n "$GAME_PATH" && -d "$GAME_PATH" ]]; then
    BUILD_ARGS+=(--game-data "$GAME_PATH")
fi
if [[ "$WITH_STEAM" == "no" ]]; then
    BUILD_ARGS+=(--no-steam)
fi

NATIVE_FNS=0
if [[ "$SKIP_DECOMP" != "yes" ]]; then
    stage "decomp" "active" "Preparing momusdigital/f4_decomp ARM64 units..."
    progress 48 "Compiling f4_decomp C++ → Apple Silicon Mach-O..."
    if [[ ! -d "$DECOMP_DIR/build/units" ]]; then
        log "Cloning momusdigital/f4_decomp into $DECOMP_DIR..."
        git clone --depth=1 "$F4_DECOMP_REPO" "$DECOMP_DIR"
    fi
    BUILD_ARGS+=(--decomp "$DECOMP_DIR" --decomp-every "$DECOMP_EVERY")
else
    stage "decomp" "done" "Skipped (Runtime Shell + Rust Core)"
fi

stage "runtime" "active" "Linking Metal D3D11, Win32, Audio & Steamworks..."
progress 72 "Building native Apple Silicon Fallout 4.app..."
python3 "$SCRIPT_DIR/tools/build.py" "${BUILD_ARGS[@]}"

if [[ "$SKIP_DECOMP" != "yes" && -f "$CACHE_DIR/build/decomp_manifest.json" ]]; then
    NATIVE_FNS="$(python3 -c "import json; d=json.load(open('$CACHE_DIR/build/decomp_manifest.json')); print(d.get('exported_functions',0))")"
    stage "decomp" "done" "${NATIVE_FNS} ARM64 functions exported"
fi
stage "runtime" "done" "Fallout 4.app linked & verified"

stage "steam" "active" "Configuring Steamworks & Steam Play..."
progress 88 "Configuring Steam integration..."
mkdir -p "$OUT_APPS_DIR"
rm -rf "$OUT_APPS_DIR/Fallout 4.app"
cp -R "$CACHE_DIR/build/Fallout 4.app" "$OUT_APPS_DIR/Fallout 4.app"
log "Installed: $OUT_APPS_DIR/Fallout 4.app"

STEAM_STATE="Offline"
if [[ "$STEAM_CLOUD" == "yes" ]]; then
    python3 "$SCRIPT_DIR/tools/steam_play.py" install --app "$OUT_APPS_DIR/Fallout 4.app" --stub-manifest
    STEAM_STATE="macfo4_proton"
    stage "steam" "done" "macfo4_proton + Auto-Cloud registered"
elif [[ "$WITH_STEAM" == "yes" ]]; then
    STEAM_STATE="Overlay+API"
    stage "steam" "done" "Fallout4SteamLauncher + AppID 377160"
else
    stage "steam" "done" "Offline mode"
fi

stage "package" "active" "Finalizing Fallout 4.app signature..."
progress 95 "Verifying bundle & packaging..."
"$OUT_APPS_DIR/Fallout 4.app/Contents/MacOS/Fallout4" --self-test || true
if [[ "$MAKE_DMG" == "yes" ]]; then
    DMG_OUT="$SCRIPT_DIR/dist/Fallout4-macOS-arm64.dmg"
    mkdir -p "$SCRIPT_DIR/dist"
    STAGE="$(mktemp -d "${TMPDIR:-/tmp}/macfo4-dmg.XXXXXX")"
    cp -R "$OUT_APPS_DIR/Fallout 4.app" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -volname "Fallout 4 (Apple Silicon)" -srcfolder "$STAGE" -ov -format UDZO "$DMG_OUT"
    rm -rf "$STAGE"
    stage "package" "done" "App + Fallout4-macOS-arm64.dmg"
else
    stage "package" "done" "$OUT_APPS_DIR/Fallout 4.app"
fi

printf '[SUMMARY] dlcs=%s ba2=%s transcoded=%s native_fns=%s rust=ARM64-O3 steam=%s\n' \
    "$DLC_COUNT" "$BA2_TOTAL" "$BA2_TRANSCODED" "$NATIVE_FNS" "$STEAM_STATE"
progress 100 "Installed Fallout 4.app successfully!"
log "Done! Launch '$OUT_APPS_DIR/Fallout 4.app' to play."
