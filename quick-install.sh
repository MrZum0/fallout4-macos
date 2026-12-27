#!/bin/bash
# MacFO4 — Native Apple Silicon macOS Builder & Packager for Fallout 4 + All 6 DLCs.
# Modeled after `pedroh77/MacBeth/quick-install.sh`, powered by `momusdigital/f4_decomp`
# and our `OpenFO4`-inspired Rust acceleration core (`libf4_rust_core`).
#
# Zero copyrighted game assets or binaries are distributed. You must provide your own
# legally owned PC copy of Fallout 4 (Steam AppID 377160 or GOG GOTY 1998527297).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE_DIR="${MACFO4_CACHE_DIR:-$HOME/Library/Caches/MacFO4}"
DECOMP_DIR="${MACFO4_DECOMP_DIR:-$CACHE_DIR/f4_decomp}"
OUT_APPS_DIR="${MACFO4_APPS_DIR:-$HOME/Applications}"
USER_DOCS_DIR="$HOME/Library/Application Support/Fallout4/UserDocuments/My Games/Fallout4"

F4_DECOMP_REPO="https://github.com/momusdigital/f4_decomp.git"
GOGDL_VERSION="v1.4.0"
GOGDL_URL="https://github.com/Heroic-Games-Launcher/heroic-gogdl/releases/download/${GOGDL_VERSION}/gogdl_macos_arm64"
GOGDL_SHA256="af167d29ca822f495ff677d03c40bb9d6dc5535dac1f30d71775c91fe844149c"
GOG_FO4_GOTY_ID="1998527297"

DOWNLOAD_MODE=""
GAME_PATH=""
WITH_STEAM="yes"
STEAM_CLOUD="no"
MAKE_DMG="no"
SKIP_DECOMP="no"
TRANSCODE_NEXTGEN="yes"
DECOMP_EVERY="1"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 8)"

usage() {
    cat <<EOF
Usage: ./quick-install.sh [options] [game_folder]

Options:
  --download-steam         Download Fallout 4 (1.10.163 + owned DLC depots) via steamcmd
  --download-gog           Download Fallout 4 GOTY (1.10.163 + all 6 DLCs) via gogdl
  --steam-cloud            Register macfo4_proton Steam Play tool + Steam Auto-Cloud saves
  --no-steam               Build offline app bundle (disable Steam Overlay & Steamworks)
  --decomp-dir <path>      Use an existing local clone of momusdigital/f4_decomp
  --skip-decomp            Build runtime shell & Rust core only (for fast launcher/dev tests)
  --no-nextgen-transcode   Skip automatic Next-Gen BA2 v7/v8 -> v1 compatibility transcoding
  --dmg                    Also package "Fallout 4.dmg" alongside ~/Applications/Fallout 4.app
  --jobs <N>               Parallel compiler jobs (default: ${JOBS})
  -h, --help               Show this help text
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --download-steam) DOWNLOAD_MODE="steam"; shift ;;
        --download-gog) DOWNLOAD_MODE="gog"; shift ;;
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
progress() {
    if [[ "${MACFO4_GUI:-0}" == "1" ]]; then
        printf '@@PROGRESS %s\n' "$1"
    fi
}

progress 5
log "Checking Apple Silicon toolchain (Clang, Rust/Cargo, Python 3)..."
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
        "$HOME/Games/Fallout 4"
        "$HOME/Downloads/Fallout 4"
        "$HOME/Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Fallout 4"
        "$HOME/Library/Containers/com.isaacmarovitz.Whisky/Bottles"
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
    log "Downloading Fallout 4 PC 1.10.163 + DLC depots via steamcmd..."
    printf 'Steam username: '
    read -r STEAM_USER
    steamcmd +@sSteamCmdForcePlatformType windows \
        +force_install_dir "$target" \
        +login "$STEAM_USER" \
        +download_depot 377160 377161 7497069378349273908 \
        +download_depot 377160 377162 5819088023757897745 \
        +download_depot 377160 377163 5847529232406005096 \
        +download_depot 377160 377164 2178106366609958945 \
        +download_depot 377160 435870 1691678129192680960 \
        +download_depot 377160 435880 1255562923187931216 \
        +download_depot 377160 435881 1207717296920736193 \
        +download_depot 377160 480630 5527412439359349504 \
        +download_depot 377160 480631 6599384245424196557 \
        +download_depot 377160 490650 4873048792354485093 \
        +quit
    GAME_PATH="$target"
}

download_from_gog() {
    local gogdl="$CACHE_DIR/gogdl"
    local target="$CACHE_DIR/gog_fo4"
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

progress 20
if [[ -n "$GAME_PATH" && -d "$GAME_PATH" ]]; then
    log "Scanning Fallout 4 & all 6 official DLCs in: $GAME_PATH"
    if [[ "$TRANSCODE_NEXTGEN" == "yes" ]]; then
        python3 "$SCRIPT_DIR/tools/dlc_manager.py" "$GAME_PATH" \
            --write-docs "$USER_DOCS_DIR" \
            --transcode-nextgen-dir "$CACHE_DIR/ba2_v1_compat"
    else
        python3 "$SCRIPT_DIR/tools/dlc_manager.py" "$GAME_PATH" --write-docs "$USER_DOCS_DIR"
    fi
else
    log "No local Fallout 4 game directory specified; building standalone native app shell."
    log "Place Fallout4.exe (1.10.163) + Data/ in ~/Library/Application Support/Fallout4/GameData or set FO4_ROOT."
fi

progress 35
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

if [[ "$SKIP_DECOMP" != "yes" ]]; then
    if [[ ! -d "$DECOMP_DIR/build/units" ]]; then
        log "Cloning momusdigital/f4_decomp into $DECOMP_DIR..."
        git clone --depth=1 "$F4_DECOMP_REPO" "$DECOMP_DIR"
    fi
    BUILD_ARGS+=(--decomp "$DECOMP_DIR" --decomp-every "$DECOMP_EVERY")
fi

progress 50
log "Building Rust acceleration core + native Apple Silicon Fallout 4.app..."
python3 "$SCRIPT_DIR/tools/build.py" "${BUILD_ARGS[@]}"

progress 88
mkdir -p "$OUT_APPS_DIR"
rm -rf "$OUT_APPS_DIR/Fallout 4.app"
cp -R "$CACHE_DIR/build/Fallout 4.app" "$OUT_APPS_DIR/Fallout 4.app"
log "Installed: $OUT_APPS_DIR/Fallout 4.app"

if [[ "$STEAM_CLOUD" == "yes" ]]; then
    log "Registering Steam Play compatibility tool (macfo4_proton) + Auto-Cloud..."
    python3 "$SCRIPT_DIR/tools/steam_play.py" install --app "$OUT_APPS_DIR/Fallout 4.app" --stub-manifest
fi

if [[ "$MAKE_DMG" == "yes" ]]; then
    DMG_OUT="$SCRIPT_DIR/dist/Fallout4-macOS-arm64.dmg"
    mkdir -p "$SCRIPT_DIR/dist"
    STAGE="$(mktemp -d "${TMPDIR:-/tmp}/macfo4-dmg.XXXXXX")"
    cp -R "$OUT_APPS_DIR/Fallout 4.app" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -volname "Fallout 4 (Apple Silicon)" -srcfolder "$STAGE" -ov -format UDZO "$DMG_OUT"
    rm -rf "$STAGE"
    log "Created DMG: $DMG_OUT"
fi

progress 100
log "Done! Launch '$OUT_APPS_DIR/Fallout 4.app' to play."
