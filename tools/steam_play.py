#!/usr/bin/env python3
"""Steam Play compatibility tool manager for MacFO4 (`macfo4_proton`).

Modeled after `pedroh77/MacBeth`'s `tools/steam_play.py`:
Registers MacFO4 as a custom Steam Play compatibility tool in Steam for macOS
so Windows-only Fallout 4 (AppID 377160 + all 6 official DLCs) launches from
Steam's native Play button with Steam Overlay, Achievements, DLC ownership checks,
and Steam Auto-Cloud save sync.

The internal tool ID intentionally contains "proton" (`macfo4_proton`) because
Steam for macOS maps Windows Auto-Cloud rules (`WinMyDocuments/My Games/Fallout4/Saves`)
into `steamapps/compatdata/377160/pfx/...` when the tool name contains "proton".
"""
from __future__ import annotations
import argparse
import os
import stat
import sys
from pathlib import Path

TOOL_ID = 'macfo4_proton'
TOOL_DISPLAY_NAME = 'MacFO4 (Native Apple Silicon)'
APP_ID = '377160'
APP_NAME = 'Fallout 4'
GAME_DIR = 'Fallout4'

COMPATIBILITYTOOL_VDF = f'''"compatibilitytools"
{{
  "compat_tools"
  {{
    "{TOOL_ID}"
    {{
      "install_path" "."
      "display_name" "{TOOL_DISPLAY_NAME}"
      "from_oslist" "windows"
      "to_oslist" "macos"
    }}
  }}
}}
'''

TOOLMANIFEST_VDF = '''"manifest"
{
  "version" "2"
  "commandline" "/macfo4-proton %verb%"
}
'''

LAUNCHER_SCRIPT = r'''#!/bin/bash
set -euo pipefail

TOOL_DIR="$(cd "$(dirname "$0")" && pwd)"
CONF="$TOOL_DIR/games.conf"
LOG_DIR="$HOME/Library/Logs/MacFO4"
LOG_FILE="$LOG_DIR/macfo4_proton.log"
mkdir -p "$LOG_DIR"

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG_FILE"
}

VERB="${1:-run}"
shift || true
TARGET_EXE="${1:-}"

log "invoke verb=$VERB appid=${SteamAppId:-<unset>} compat=${STEAM_COMPAT_DATA_PATH:-<unset>} target=${TARGET_EXE:-<none>}"

case "$VERB" in
    getcompatpath|getnativepath)
        printf '%s\n' "${TARGET_EXE}"
        exit 0
        ;;
    waitforexitandrun|run)
        ;;
    *)
        log "ignoring unsupported verb: $VERB"
        exit 0
        ;;
esac

if [[ -n "$TARGET_EXE" ]]; then
    EXE_BASE="$(basename "$TARGET_EXE" | tr '[:upper:]' '[:lower:]')"
    if [[ "$EXE_BASE" == "iscriptevaluator.exe" ]]; then
        log "skipping iscriptevaluator.exe"
        exit 0
    fi
fi

APPID="${SteamAppId:-${SteamGameId:-377160}}"
APP_PATH=""
if [[ -f "$CONF" ]]; then
    while IFS=$'\t' read -r cid cpath cdir; do
        [[ -z "$cid" || "$cid" == \#* ]] && continue
        if [[ "$cid" == "$APPID" ]]; then
            APP_PATH="$cpath"
            break
        fi
    done < "$CONF"
fi
if [[ -z "$APP_PATH" ]]; then
    for cand in "$HOME/Applications/Fallout 4.app" "/Applications/Fallout 4.app"; do
        if [[ -d "$cand" ]]; then
            APP_PATH="$cand"
            break
        fi
    done
fi

if [[ ! -d "$APP_PATH" ]]; then
    log "error: Fallout 4.app not found (configured: ${APP_PATH:-<none>})"
    exit 1
fi

# Symlink Steam Auto-Cloud compatdata Saves directory -> native MacFO4 Saves folder
if [[ -n "${STEAM_COMPAT_DATA_PATH:-}" ]]; then
    LOCAL_SAVES="$HOME/Library/Application Support/Fallout4/UserDocuments/My Games/Fallout4/Saves"
    CLOUD_SAVES="$STEAM_COMPAT_DATA_PATH/pfx/drive_c/users/steamuser/My Documents/My Games/Fallout4/Saves"
    mkdir -p "$LOCAL_SAVES"
    mkdir -p "$(dirname "$CLOUD_SAVES")"
    if [[ ! -L "$CLOUD_SAVES" ]]; then
        if [[ -d "$CLOUD_SAVES" ]]; then
            for f in "$CLOUD_SAVES"/*; do
                [[ -e "$f" ]] || continue
                base="$(basename "$f")"
                [[ "$base" == "steam_autocloud.vdf" ]] && continue
                [[ ! -e "$LOCAL_SAVES/$base" ]] && cp -R "$f" "$LOCAL_SAVES/$base"
            done
            rm -rf "$CLOUD_SAVES"
        fi
        ln -s "$LOCAL_SAVES" "$CLOUD_SAVES"
        log "linked Steam Auto-Cloud saves: $CLOUD_SAVES -> $LOCAL_SAVES"
    fi
fi

PLIST="$APP_PATH/Contents/Info.plist"
BUNDLE_EXE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST" 2>/dev/null || echo 'Fallout4SteamLauncher')"
BIN="$APP_PATH/Contents/MacOS/$BUNDLE_EXE"
if [[ ! -x "$BIN" ]]; then
    BIN="$APP_PATH/Contents/MacOS/Fallout4"
fi

if [[ -n "$TARGET_EXE" && ! -d "$APP_PATH/Contents/Resources/GameData" ]]; then
    GAME_ROOT="$(cd "$(dirname "$TARGET_EXE")" 2>/dev/null && pwd || true)"
    if [[ -n "$GAME_ROOT" ]]; then
        export FO4_ROOT="${FO4_ROOT:-$GAME_ROOT}"
    fi
fi

export MACFO4_STEAM_PLAY=1
export SteamAppId="$APPID"
export SteamGameId="${SteamGameId:-$APPID}"
export SteamOverlayGameId="${SteamOverlayGameId:-$APPID}"

log "exec $BIN (appid=$APPID root=${FO4_ROOT:-<bundled>})"
exec "$BIN" --direct
'''


def default_steam_root() -> Path:
    return Path.home() / 'Library/Application Support/Steam'


def compat_tool_dir(steam_root: Path) -> Path:
    return steam_root / 'compatibilitytools.d' / TOOL_ID


def find_game_app(explicit: str | None = None) -> Path:
    if explicit:
        return Path(explicit).expanduser().resolve()
    for cand in (Path.home() / 'Applications' / f'{APP_NAME}.app', Path('/Applications') / f'{APP_NAME}.app'):
        if cand.is_dir():
            return cand
    return Path.home() / 'Applications' / f'{APP_NAME}.app'


def install_tool(steam_root: Path, app_path: Path, write_manifest: bool = False) -> Path:
    tdir = compat_tool_dir(steam_root)
    tdir.mkdir(parents=True, exist_ok=True)
    (tdir / 'compatibilitytool.vdf').write_text(COMPATIBILITYTOOL_VDF, encoding='utf-8')
    (tdir / 'toolmanifest.vdf').write_text(TOOLMANIFEST_VDF, encoding='utf-8')
    launcher = tdir / 'macfo4-proton'
    launcher.write_text(LAUNCHER_SCRIPT, encoding='utf-8')
    launcher.chmod(launcher.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    (tdir / 'games.conf').write_text(
        f'# AppID\tAppBundlePath\tGameDir\n{APP_ID}\t{app_path}\t{GAME_DIR}\n',
        encoding='utf-8',
    )

    if write_manifest:
        steamapps = steam_root / 'steamapps'
        steamapps.mkdir(parents=True, exist_ok=True)
        acf = steamapps / f'appmanifest_{APP_ID}.acf'
        if not acf.exists():
            acf.write_text(
                f'''"AppState"
{{
    "appid"         "{APP_ID}"
    "Universe"      "1"
    "name"          "Fallout 4"
    "StateFlags"    "4"
    "installdir"    "Fallout 4"
}}
''',
                encoding='utf-8',
            )
    return tdir


def uninstall_tool(steam_root: Path) -> bool:
    import shutil
    tdir = compat_tool_dir(steam_root)
    if tdir.exists():
        shutil.rmtree(tdir)
        return True
    return False


def main():
    ap = argparse.ArgumentParser(description='Register MacFO4 Steam Play compatibility tool (`macfo4_proton`)')
    ap.add_argument('action', choices=('install', 'uninstall', 'status'))
    ap.add_argument('--steam-root', type=Path, default=default_steam_root())
    ap.add_argument('--app', default=None, help='Path to Fallout 4.app')
    ap.add_argument('--stub-manifest', action='store_true', help='Write stub appmanifest_377160.acf if missing')
    args = ap.parse_args()

    if args.action == 'install':
        app_path = find_game_app(args.app)
        tdir = install_tool(args.steam_root, app_path, write_manifest=args.stub_manifest)
        print(f'Installed Steam Play compatibility tool at: {tdir}')
        print(f'Bound Fallout 4 (AppID {APP_ID}) -> {app_path}')
    elif args.action == 'uninstall':
        removed = uninstall_tool(args.steam_root)
        print('Removed macfo4_proton.' if removed else 'macfo4_proton was not installed.')
    else:
        tdir = compat_tool_dir(args.steam_root)
        print(f'Tool dir: {tdir} (installed={tdir.is_dir()})')
        conf = tdir / 'games.conf'
        if conf.is_file():
            print(conf.read_text(encoding='utf-8').strip())


if __name__ == '__main__':
    main()
