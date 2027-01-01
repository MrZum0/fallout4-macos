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
DECOMP_BOOT_CLOSURE="${MACFO4_DECOMP_BOOT_CLOSURE:-1000}"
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
  --decomp-boot-closure N  Compile N-unit BFS call-graph closure from WinMain (default: 500, ~35s)
  --decomp-full            Compile all 27,045 f4_decomp units (~15-20 min first run, cached)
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
        --decomp-boot-closure) DECOMP_BOOT_CLOSURE="$2"; shift 2 ;;
        --decomp-full) DECOMP_BOOT_CLOSURE="0"; DECOMP_EVERY="1"; shift ;;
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

    local plan_json="$CACHE_DIR/steam_plan.json"
    python3 "$SCRIPT_DIR/tools/dlc_manager.py" --steamcmd-plan "$DLC_SPEC" > "$plan_json"

    # Helper: run one steamcmd batch with a list of +download_depot args
    run_steam_batch() {
        local label="$1"
        local log_file="$2"
        local depot_cnt="$3"
        local strict_flag="$4"
        shift 4
        local extra_flags=()
        [[ "$strict_flag" == "strict" ]] && extra_flags+=(--fail-on-depot-error)
        python3 "$SCRIPT_DIR/tools/download_progress.py" \
            --mode steam \
            --label "$label" \
            --depots "$depot_cnt" \
            --app-id 377160 \
            --watch-dir "$target" \
            --log "$log_file" \
            "${extra_flags[@]}" -- \
            steamcmd +@sSteamCmdForcePlatformType windows \
                +force_install_dir "$target" \
                +login "$steam_user" \
                "$@" \
                +quit
    }

    # Helper: collect all downloaded depot directories from steamcmd logs + Caskroom/Steam paths into $target
    assemble_steam_depots() {
        python3 - "$target" "$CACHE_DIR" "$(command -v steamcmd)" <<'PY'
import glob, os, re, shutil, subprocess, sys
from pathlib import Path

target = Path(sys.argv[1])
cache_dir = Path(sys.argv[2])
steamcmd_bin = sys.argv[3]

found_dirs: list[Path] = []
seen: set[str] = set()

def add_dir(p: Path):
    try:
        rp = str(p.resolve())
    except OSError:
        rp = str(p)
    if p.is_dir() and rp not in seen:
        seen.add(rp)
        found_dirs.append(p)

# 1) Parse exact paths emitted by steamcmd (`Depot download complete : "..."`, normalizing Windows backslashes)
pat = re.compile(r'Depot download complete\s*:\s*"([^"]+)"', re.IGNORECASE)
for lf in sorted(cache_dir.glob('steamcmd*.log')):
    txt = lf.read_text(encoding='utf-8', errors='replace')
    for m in pat.finditer(txt):
        raw = m.group(1).replace('\\', '/')
        add_dir(Path(raw))

# 2) Also check standard SteamCMD content roots (including Homebrew Caskroom where +download_depot writes on macOS)
roots = [
    target / 'steamapps' / 'content' / 'app_377160',
    Path.home() / 'Library' / 'Application Support' / 'Steam' / 'steamapps' / 'content' / 'app_377160',
]
try:
    sc_real = Path(steamcmd_bin).resolve()
    for anc in [sc_real.parent, sc_real.parent.parent]:
        roots.append(anc / 'steamapps' / 'content' / 'app_377160')
        roots.append(anc / 'MacOS' / 'steamapps' / 'content' / 'app_377160')
except OSError:
    pass
for pattern in (
    '/opt/homebrew/Caskroom/steamcmd/*/MacOS/steamapps/content/app_377160',
    '/usr/local/Caskroom/steamcmd/*/MacOS/steamapps/content/app_377160',
):
    for g in glob.glob(pattern):
        roots.append(Path(g))

for r in roots:
    if r.is_dir():
        for sub in sorted(r.glob('depot_*')):
            add_dir(sub)

for ddir in found_dirs:
    print(f'==> Assembling Steam depot: {ddir.name}', flush=True)
    subprocess.run(['rsync', '-a', str(ddir) + '/', str(target) + '/'], check=True)
PY
    }

    # 1) Download the 4 required Fallout 4 1.10.163 Base Game depots (with 1 automatic retry for missing depots on CDN hiccup)
    BASE_ARGS=()
    while IFS= read -r tok; do
        [[ -n "$tok" ]] && BASE_ARGS+=("$tok")
    done < <(python3 -c '
import json, sys
p = json.load(open(sys.argv[1]))
for d in p["base"]:
    print("+download_depot")
    print(d["appid"])
    print(d["depot"])
    print(d["manifest"])
' "$plan_json")

    log "Downloading Fallout 4 Base Game 1.10.163 (4 core depots, lang: ${LANG_CODE}) via steamcmd..."
    if ! run_steam_batch "Downloading Fallout 4 Base Game" "$CACHE_DIR/steamcmd.log" 4 strict "${BASE_ARGS[@]}"; then
        # Check which base depots did NOT complete and retry them once (reusing cached Steam credentials)
        RETRY_ARGS=()
        local retry_cnt=0
        while IFS= read -r tok; do
            if [[ -n "$tok" ]]; then
                RETRY_ARGS+=("$tok")
                [[ "$tok" == "+download_depot" ]] && retry_cnt=$((retry_cnt + 1))
            fi
        done < <(python3 - "$plan_json" "$CACHE_DIR/steamcmd.log" <<'PY'
import json, re, sys
from pathlib import Path
plan = json.load(open(sys.argv[1]))
log_txt = Path(sys.argv[2]).read_text(encoding='utf-8', errors='replace') if Path(sys.argv[2]).is_file() else ''
done = set(re.findall(r'Depot download complete\s*:.*depot_(\d+)', log_txt, re.IGNORECASE))
for d in plan['base']:
    if str(d['depot']) not in done:
        print('+download_depot')
        print(d['appid'])
        print(d['depot'])
        print(d['manifest'])
PY
        )
        if [[ "$retry_cnt" -gt 0 ]]; then
            log "Retrying ${retry_cnt} incomplete base depot(s) via steamcmd (using cached credentials)..."
            run_steam_batch "Retrying Fallout 4 Base Game" "$CACHE_DIR/steamcmd_retry.log" "$retry_cnt" strict "${RETRY_ARGS[@]}" \
                || die "SteamCMD base game download failed. Check $CACHE_DIR/steamcmd.log"
        fi
    fi

    # 2) Download each selected optional DLC independently (skips DLCs not owned on this Steam account gracefully)
    local dlc_count
    dlc_count="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["dlcs"]))' "$plan_json")"
    if [[ "$dlc_count" -gt 0 ]]; then
        log "Downloading up to ${dlc_count} selected optional DLC(s) (unowned DLCs will be skipped automatically)..."
        local idx=0
        while [[ "$idx" -lt "$dlc_count" ]]; do
            local dlc_name dlc_slug
            dlc_name="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["dlcs"][int(sys.argv[2])]["name"])' "$plan_json" "$idx")"
            dlc_slug="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["dlcs"][int(sys.argv[2])]["filename"])' "$plan_json" "$idx")"
            DLC_ARGS=()
            local d_cnt=0
            while IFS= read -r tok; do
                if [[ -n "$tok" ]]; then
                    DLC_ARGS+=("$tok")
                    [[ "$tok" == "+download_depot" ]] && d_cnt=$((d_cnt + 1))
                fi
            done < <(python3 -c '
import json, sys
g = json.load(open(sys.argv[1]))["dlcs"][int(sys.argv[2])]
for d in g["depots"]:
    print("+download_depot")
    print(d["appid"])
    print(d["depot"])
    print(d["manifest"])
' "$plan_json" "$idx")
            log "Fetching optional DLC: ${dlc_name}..."
            if ! run_steam_batch "Downloading ${dlc_name}" "$CACHE_DIR/steamcmd_dlc_${dlc_slug}.log" "$d_cnt" strict "${DLC_ARGS[@]}"; then
                log "Skipping optional DLC '${dlc_name}' (not owned on this Steam account or manifest unavailable)."
            fi
            idx=$((idx + 1))
        done
    fi

    assemble_steam_depots
    if [[ ! -f "$target/Fallout4.exe" && ! -f "$target/Data/Fallout4.esm" ]]; then
        die "SteamCMD completed but Fallout4.exe / Data/Fallout4.esm were not found in $target. Check $CACHE_DIR/steamcmd.log"
    fi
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
        --watch-dir "$target" \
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
    if [[ "$DECOMP_BOOT_CLOSURE" -gt 0 ]]; then
        step 4 "Compiling f4_decomp WinMain ARM64 boot closure (${DECOMP_BOOT_CLOSURE} units, cached)..."
    else
        step 4 "Compiling full momusdigital/f4_decomp tree → Apple Silicon ARM64 Mach-O..."
    fi
    if [[ ! -d "$DECOMP_DIR/build/units" ]]; then
        log "Cloning momusdigital/f4_decomp into $DECOMP_DIR..."
        git clone --depth=1 "$F4_DECOMP_REPO" "$DECOMP_DIR"
    fi
    BUILD_ARGS+=(
        --decomp "$DECOMP_DIR"
        --decomp-every "$DECOMP_EVERY"
        --decomp-boot-closure "$DECOMP_BOOT_CLOSURE"
        --decomp-cache-dir "$CACHE_DIR/decomp_cache"
    )
else
    step 4 "Skipping f4_decomp compile (fast runtime shell mode)..."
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
