#!/bin/bash
# MacFO4 — Native Apple Silicon macOS Downloader, Converter & Packager for Fallout 4
# (Base Game Only or Optional DLCs).
# Emits MacBeth-compatible `@@STEP`, `@@DL_PROGRESS`, `@@PROMPT`, `@@PROGRESS`, `@@DONE`, `@@ERROR`
# markers for MacFO4 Installer.app alongside clean terminal output.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE_DIR="${MACFO4_CACHE_DIR:-$HOME/Library/Caches/MacFO4}"
DECOMP_DIR="${MACFO4_DECOMP_DIR:-$CACHE_DIR/f4_decomp}"
OUT_APPS_DIR="${MACFO4_DEST_DIR:-${MACFO4_APPS_DIR:-$HOME/Applications}}"
USER_DOCS_DIR="${MACFO4_USER_DOCS_DIR:-$HOME/Library/Application Support/Fallout4/UserDocuments/My Games/Fallout4}"

F4_DECOMP_REPO="https://github.com/momusdigital/f4_decomp.git"
GOGDL_VERSION="v1.4.0"
GOGDL_URL="https://github.com/Heroic-Games-Launcher/heroic-gogdl/releases/download/${GOGDL_VERSION}/gogdl_macos_arm64"
GOGDL_SHA256="af167d29ca822f495ff677d03c40bb9d6dc5535dac1f30d71775c91fe844149c"
GOG_FO4_GOTY_ID="1998527297"

DOWNLOAD_MODE=""
GAME_PATH=""
LANG_CODE="en"
DLC_SPEC="${MACFO4_DLCS:-all}"
INCLUDE_CC="${MACFO4_INCLUDE_CC:-yes}"
WITH_STEAM="yes"
STEAM_CLOUD="no"
MAKE_DMG="no"
SKIP_DECOMP="no"
TRANSCODE_NEXTGEN="yes"
KEEP_CACHE="yes"
DECOMP_EVERY="${MACFO4_DECOMP_EVERY:-1}"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 8)"

usage() {
    cat <<EOF
Usage: ./quick-install.sh [options] [game_folder_or_app_or_gog_exe]

Options:
  --download-steam         Download Fallout 4 (1.10.163 + selected optional DLCs) via steamcmd
  --download-gog           Download Fallout 4 GOTY (1.10.163) via gogdl
  --lang <code>            Game language code (en, fr, de, es, it, pl, ru, ja, zh; default: en)
  --base-only, --no-dlcs   Base Game Only mode (Fallout4.esm only; skip all 6 DLCs)
  --dlcs <spec>            Optional DLC selection: all | none | comma-separated slugs
  --no-creation-club       Do not auto-enable Creation Club plugins (cc*.esl)
  --steam-cloud            Register macfo4_proton Steam Play tool + Steam Auto-Cloud saves
  --no-steam               Build offline app bundle (disable Steam Overlay & Steamworks)
  --decomp-dir <path>      Use an existing local clone of momusdigital/f4_decomp
  --skip-decomp            Build runtime shell & Rust core only (for fast launcher/dev tests)
  --no-nextgen-transcode   Skip automatic Next-Gen BA2 v7/v8 -> v1 compatibility transcoding
  --keep-cache             Keep ~/Library/Caches/MacFO4 after installation (default)
  --clean-cache            Remove temporary build artifacts after installation
  --dmg                    Also package "Fallout4-macOS-arm64.dmg"
  --jobs <N>               Parallel compiler jobs (default: ${JOBS})
  -h, --help               Show this help text
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --download-steam) DOWNLOAD_MODE="steam"; shift ;;
        --download-gog) DOWNLOAD_MODE="gog"; shift ;;
        --lang) LANG_CODE="$2"; shift 2 ;;
        --base-only|--no-dlcs) DLC_SPEC="none"; shift ;;
        --dlcs) DLC_SPEC="$2"; shift 2 ;;
        --no-creation-club) INCLUDE_CC="no"; shift ;;
        --steam-cloud) STEAM_CLOUD="yes"; WITH_STEAM="yes"; shift ;;
        --no-steam) WITH_STEAM="no"; STEAM_CLOUD="no"; shift ;;
        --decomp-dir) DECOMP_DIR="$2"; shift 2 ;;
        --skip-decomp) SKIP_DECOMP="yes"; shift ;;
        --no-nextgen-transcode) TRANSCODE_NEXTGEN="no"; shift ;;
        --keep-cache) KEEP_CACHE="yes"; shift ;;
        --clean-cache) KEEP_CACHE="no"; shift ;;
        --dmg) MAKE_DMG="yes"; shift ;;
        --jobs) JOBS="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) GAME_PATH="$1"; shift ;;
    esac
done

log()  { printf '==> %s\n' "$*"; }
step() { printf '@@STEP %s/7 %s\n' "$1" "$2"; }
die()  { printf '@@ERROR %s\n' "$*" >&2; printf 'error: %s\n' "$*" >&2; exit 1; }

if [[ "$(uname -sm)" != "Darwin arm64" ]]; then
    die "MacFO4 requires an Apple Silicon Mac (arm64)."
fi

for tool in clang cargo python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        die "Required tool '$tool' not found in PATH."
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
        if [[ -f "$c/Fallout4.exe" || -f "$c/Data/Fallout4.esm" ]]; then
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
        die "steamcmd not installed. Install via Homebrew: brew install --cask steamcmd"
    fi
    local steam_user="${MACFO4_STEAM_USER:-}"
    if [[ -z "$steam_user" ]]; then
        printf 'Steam username: '
        read -r steam_user
    fi
    [[ -n "$steam_user" ]] || die "Steam username is required."

    DEPOT_ARGS=()
    local depot_count=0
    while IFS= read -r tok; do
        if [[ -n "$tok" ]]; then
            DEPOT_ARGS+=("$tok")
            [[ "$tok" == "+download_depot" ]] && depot_count=$((depot_count + 1))
        fi
    done < <(python3 "$SCRIPT_DIR/tools/dlc_manager.py" --steamcmd-depots "$DLC_SPEC" | tr ' ' '\n')

    log "Downloading Fallout 4 PC 1.10.163 (${depot_count} depots, DLC spec: ${DLC_SPEC}, lang: ${LANG_CODE}) via steamcmd..."
    python3 "$SCRIPT_DIR/tools/download_progress.py" \
        --mode steam \
        --label "Downloading Fallout 4" \
        --depots "$depot_count" \
        --log "$CACHE_DIR/steamcmd.log" -- \
        steamcmd +@sSteamCmdForcePlatformType windows \
            +force_install_dir "$target" \
            +login "$steam_user" \
            "${DEPOT_ARGS[@]}" \
            +quit || die "SteamCMD download failed. Check $CACHE_DIR/steamcmd.log"

    # Assemble downloaded Steam depots into target root (steamcmd may write under target/ or ~/Library/Application Support/Steam/)
    local droot
    for droot in "$target/steamapps/content/app_377160" "$HOME/Library/Application Support/Steam/steamapps/content/app_377160"; do
        if [[ -d "$droot" ]]; then
            for ddir in "$droot"/depot_*; do
                [[ -d "$ddir" ]] && rsync -a "$ddir/" "$target/"
            done
        fi
    done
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
    local auth_cfg="$CACHE_DIR/gog_auth.json"
    if [[ -n "${MACFO4_GOG_AUTH_URL:-}" ]]; then
        local code
        code="$(python3 -c "import sys,urllib.parse as u; q=u.parse_qs(u.urlparse(sys.argv[1]).query); print((q.get('code') or [''])[0])" "$MACFO4_GOG_AUTH_URL")"
        [[ -n "$code" ]] || die "Could not find '?code=...' inside the pasted GOG login URL."
        "$gogdl" --auth-config-path "$auth_cfg" auth --code "$code" || die "GOG authentication failed."
    else
        "$gogdl" --auth-config-path "$auth_cfg" auth || die "GOG authentication failed."
    fi
    log "Downloading Fallout 4 GOTY (1.10.163, lang: ${LANG_CODE}) via gogdl..."
    python3 "$SCRIPT_DIR/tools/download_progress.py" \
        --mode gog \
        --label "Downloading Fallout 4 GOTY (GOG)" \
        --log "$CACHE_DIR/gogdl.log" -- \
        "$gogdl" --auth-config-path "$auth_cfg" download "$GOG_FO4_GOTY_ID" \
            --platform windows --lang "$LANG_CODE" --path "$target" \
        || die "GOG download failed. Check $CACHE_DIR/gogdl.log"
    GAME_PATH="$target"
}

step 1 "Preparing Fallout 4 source files..."
GAME_PATH_LOWER="$(printf '%s' "$GAME_PATH" | tr '[:upper:]' '[:lower:]')"
if [[ "$DOWNLOAD_MODE" == "steam" ]]; then
    download_from_steam
elif [[ "$DOWNLOAD_MODE" == "gog" ]]; then
    download_from_gog
elif [[ -n "$GAME_PATH" && -f "$GAME_PATH" && "$GAME_PATH_LOWER" == *.exe ]]; then
    # Extract GOG setup_fallout_4*.exe offline installer via innoextract if dropped
    if ! command -v innoextract >/dev/null 2>&1; then
        die "Extracting GOG setup_*.exe requires innoextract (brew install innoextract)."
    fi
    local_extract="$CACHE_DIR/gog_extracted"
    mkdir -p "$local_extract"
    log "Extracting GOG installer $(basename "$GAME_PATH") via innoextract..."
    innoextract --extract --output-dir "$local_extract" "$GAME_PATH"
    GAME_PATH="$local_extract"
elif [[ -n "$GAME_PATH" && -d "$GAME_PATH/Contents/Resources/GameData" ]]; then
    GAME_PATH="$GAME_PATH/Contents/Resources/GameData"
elif [[ -z "$GAME_PATH" ]]; then
    GAME_PATH="$(detect_local_game || true)"
fi

step 2 "Scanning Base Game, optional DLCs (${DLC_SPEC}) & Next-Gen BA2 archives..."
if [[ -n "$GAME_PATH" && -d "$GAME_PATH" ]]; then
    SCAN_JSON="$CACHE_DIR/last_scan.json"
    DLC_MGR_ARGS=("$GAME_PATH" --write-docs "$USER_DOCS_DIR" --dlcs "$DLC_SPEC")
    [[ "$INCLUDE_CC" == "no" ]] && DLC_MGR_ARGS+=(--no-creation-club)
    [[ "$TRANSCODE_NEXTGEN" == "yes" ]] && DLC_MGR_ARGS+=(--transcode-nextgen-dir "$CACHE_DIR/ba2_v1_compat")
    python3 "$SCRIPT_DIR/tools/dlc_manager.py" "${DLC_MGR_ARGS[@]}" > "$SCAN_JSON"
    DLC_COUNT="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("enabled_dlc_count", d.get("official_dlc_count",0)))' "$SCAN_JSON")"
    BA2_TRANSCODED="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("transcoded_ba2_count",0))' "$SCAN_JSON")"
    log "Configured load order (${DLC_COUNT}/6 DLCs active; ${BA2_TRANSCODED} Next-Gen BA2 transcoded)."
else
    log "No local Fallout 4 game directory specified; building standalone native app shell."
fi

step 3 "Building Rust acceleration core (libf4_rust_core.a)..."
cargo build --release --manifest-path "$SCRIPT_DIR/rust/f4_rust_core/Cargo.toml"

BUILD_ARGS=(
    --out-dir "$CACHE_DIR/build"
    --jobs "$JOBS"
)
[[ -n "$GAME_PATH" && -d "$GAME_PATH" ]] && BUILD_ARGS+=(--game-data "$GAME_PATH")
[[ "$WITH_STEAM" == "no" ]] && BUILD_ARGS+=(--no-steam)

if [[ "$SKIP_DECOMP" != "yes" ]]; then
    step 4 "Compiling momusdigital/f4_decomp C++ → Apple Silicon ARM64 Mach-O..."
    if [[ ! -d "$DECOMP_DIR/build/units" ]]; then
        log "Cloning momusdigital/f4_decomp into $DECOMP_DIR..."
        git clone --depth=1 "$F4_DECOMP_REPO" "$DECOMP_DIR"
    fi
    BUILD_ARGS+=(--decomp "$DECOMP_DIR" --decomp-every "$DECOMP_EVERY")
else
    step 4 "Skipping full f4_decomp compile (fast runtime shell mode)..."
fi

step 5 "Linking Metal 3 D3D11, AVFoundation Bink2, Havok Frame Pacer, F4SE & Steamworks..."
python3 "$SCRIPT_DIR/tools/build.py" "${BUILD_ARGS[@]}"

step 6 "Installing Fallout 4.app & configuring Steam Play..."
mkdir -p "$OUT_APPS_DIR"
FINAL_APP="$OUT_APPS_DIR/Fallout 4.app"
rm -rf "$FINAL_APP"
cp -R "$CACHE_DIR/build/Fallout 4.app" "$FINAL_APP"
log "Installed: $FINAL_APP"

if [[ "$STEAM_CLOUD" == "yes" ]]; then
    python3 "$SCRIPT_DIR/tools/steam_play.py" install --app "$FINAL_APP" --stub-manifest
fi

step 7 "Verifying bundle & finalizing..."
"$FINAL_APP/Contents/MacOS/Fallout4" --self-test || true
FINAL_OUTPUT="$FINAL_APP"
if [[ "$MAKE_DMG" == "yes" ]]; then
    DMG_OUT="$OUT_APPS_DIR/Fallout4-macOS-arm64.dmg"
    STAGE="$(mktemp -d "${TMPDIR:-/tmp}/macfo4-dmg.XXXXXX")"
    cp -R "$FINAL_APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -volname "Fallout 4 (Apple Silicon)" -srcfolder "$STAGE" -ov -format UDZO "$DMG_OUT"
    rm -rf "$STAGE"
    FINAL_OUTPUT="$DMG_OUT"
fi

if [[ "$KEEP_CACHE" == "no" ]]; then
    rm -rf "$CACHE_DIR/build"
fi

printf '@@DONE %s\n' "$FINAL_OUTPUT"
log "Done! Launch '$FINAL_APP' to play."
