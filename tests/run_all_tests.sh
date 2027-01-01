#!/bin/bash
# End-to-end verification suite for MacFO4 on Apple Silicon macOS.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
CLANG="$(xcrun --sdk macosx --find clang)"

echo "==> [1/5] Rust acceleration core unit tests (cargo test)..."
cargo test --manifest-path "$REPO_ROOT/rust/f4_rust_core/Cargo.toml"
cargo build --release --manifest-path "$REPO_ROOT/rust/f4_rust_core/Cargo.toml"

echo "==> [2/5] Compiling & running native runtime + EH/SEH + F4SE + Pacer + XAudio2 + Bink2 + Metal 3 MRT/MetalFX test..."
TMP_BIN="/tmp/macfo4_test_runtime"
"$CLANG" -target arm64-apple-macos14.0 -isysroot "$SDK" -O2 -fobjc-arc \
    -Wall -Wextra -Wno-deprecated-declarations \
    -I"$REPO_ROOT/include" -I"$REPO_ROOT/runtime/include" \
    "$REPO_ROOT/tests/test_runtime.m" \
    "$REPO_ROOT/runtime/src/f4_pe_loader.c" \
    "$REPO_ROOT/runtime/src/f4_eh_unwind.c" \
    "$REPO_ROOT/runtime/src/f4_f4se.c" \
    "$REPO_ROOT/runtime/src/f4_frame_pacing.c" \
    "$REPO_ROOT/runtime/src/f4_win32_kernel.c" \
    "$REPO_ROOT/runtime/src/f4_win32_fs.c" \
    "$REPO_ROOT/runtime/src/f4_win32_user.c" \
    "$REPO_ROOT/runtime/src/f4_crt_shims.c" \
    "$REPO_ROOT/runtime/src/f4_steam.c" \
    "$REPO_ROOT/runtime/src/f4_xaudio2.c" \
    "$REPO_ROOT/runtime/src/f4_gfsdk_nvapi.c" \
    "$REPO_ROOT/runtime/src/f4_bink2.m" \
    "$REPO_ROOT/runtime/src/f4_d3d11_metal.m" \
    "$REPO_ROOT/runtime/src/f4_input.m" \
    "$REPO_ROOT/rust/f4_rust_core/target/release/libf4_rust_core.a" \
    -lz -lpthread \
    -framework Foundation -framework Metal -framework QuartzCore \
    -framework GameController -framework AudioToolbox \
    -framework AVFoundation -framework CoreMedia -framework CoreVideo \
    -o "$TMP_BIN"
"$TMP_BIN"
rm -f "$TMP_BIN"

echo "==> [3/5] Testing Steam Play (macfo4_proton), Optional DLCs, MO2 Import & FOMOD..."
TMP_STEAM="$(mktemp -d /tmp/macfo4_steam_test.XXXXXX)"
python3 "$REPO_ROOT/tools/steam_play.py" install --steam-root "$TMP_STEAM" --app "/Applications/Fallout 4.app" --stub-manifest
test -x "$TMP_STEAM/compatibilitytools.d/macfo4_proton/macfo4-proton"
test -f "$TMP_STEAM/steamapps/appmanifest_377160.acf"
python3 "$REPO_ROOT/tools/steam_play.py" status --steam-root "$TMP_STEAM"
python3 "$REPO_ROOT/tools/steam_play.py" uninstall --steam-root "$TMP_STEAM"

# Verify Base-Game-Only SteamCMD depots (exact 1.10.163 manifests, no DLC depots 435870..490650)
BASE_DEPOTS="$(python3 "$REPO_ROOT/tools/dlc_manager.py" --steamcmd-depots none)"
echo "$BASE_DEPOTS" | grep -q "377161 7497069378349273908"
echo "$BASE_DEPOTS" | grep -q "377162 5847529232406005096"
echo "$BASE_DEPOTS" | grep -q "377163 5819088023757897745"
echo "$BASE_DEPOTS" | grep -q "377164 2178106366609958945"
! echo "$BASE_DEPOTS" | grep -q "435870"

# Verify custom DLC subset SteamCMD depots (Far Harbor content + English voice depot; Vault-Tec exact manifest)
FH_DEPOTS="$(python3 "$REPO_ROOT/tools/dlc_manager.py" --steamcmd-depots far_harbor)"
echo "$FH_DEPOTS" | grep -q "435881 1207717296920736193"
echo "$FH_DEPOTS" | grep -q "435882 8482181819175811242"
! echo "$FH_DEPOTS" | grep -q "490650"
VT_DEPOTS="$(python3 "$REPO_ROOT/tools/dlc_manager.py" --steamcmd-depots vault_tec)"
echo "$VT_DEPOTS" | grep -q "480631 6588493486198824788"

# Verify MO2 profile import + FOMOD ModuleConfig.xml inspector
mkdir -p "$TMP_STEAM/game/Data" "$TMP_STEAM/mo2" "$TMP_STEAM/docs" "$TMP_STEAM/fomod_mod/fomod"
python3 -c "
from pathlib import Path
import struct
def tes4(masters=()):
    sub = bytearray(b'HEDR' + struct.pack('<HfII', 12, 0.95, 100, 0x800))
    for m in masters:
        b = m.encode() + b'\x00'
        sub += b'MAST' + struct.pack('<H', len(b)) + b + b'DATA' + struct.pack('<HQ', 8, 0)
    return b'TES4' + struct.pack('<IIIII', len(sub), 1, 0, 0, 0) + bytes(sub)
d = Path('$TMP_STEAM/game/Data')
(d / 'Fallout4.esm').write_bytes(tes4())
(d / 'DLCRobot.esm').write_bytes(tes4(['Fallout4.esm']))
(d / 'BaseMod.esp').write_bytes(tes4(['Fallout4.esm']))
(d / 'CoastOnlyMod.esp').write_bytes(tes4(['Fallout4.esm', 'DLCCoast.esm']))
"
printf '+BaseMod\n-DisabledMod\n' > "$TMP_STEAM/mo2/modlist.txt"
printf '*DLCRobot.esm\n*BaseMod.esp\n*CoastOnlyMod.esp\n' > "$TMP_STEAM/mo2/plugins.txt"
python3 "$REPO_ROOT/tools/mod_manager.py" mo2-import "$TMP_STEAM/mo2" \
    --game-root "$TMP_STEAM/game" --user-docs "$TMP_STEAM/docs" --dlcs none | grep -q '"BaseMod.esp"'
! grep -q "DLCRobot.esm" "$TMP_STEAM/docs/Plugins.txt"
! grep -q "CoastOnlyMod.esp" "$TMP_STEAM/docs/Plugins.txt"

cat > "$TMP_STEAM/fomod_mod/fomod/ModuleConfig.xml" <<'XML'
<config><moduleName>MacFO4 Test FOMOD</moduleName><installSteps><installStep name="Options"><optionalFileGroups><group name="Main" type="SelectAny"><plugins><plugin name="Base Patch"><files><file source="BaseMod.esp" destination="BaseMod.esp"/></files></plugin></plugins></group></optionalFileGroups></installStep></installSteps></config>
XML
python3 "$REPO_ROOT/tools/mod_manager.py" fomod-inspect "$TMP_STEAM/fomod_mod" | grep -q '"MacFO4 Test FOMOD"'
rm -rf "$TMP_STEAM"

echo "==> [4/5] Building standalone Fallout 4.app & running --self-test..."
python3 "$REPO_ROOT/tools/build.py" --out-dir "$REPO_ROOT/build/verify_app"
"$REPO_ROOT/build/verify_app/Fallout 4.app/Contents/MacOS/Fallout4" --self-test
file "$REPO_ROOT/build/verify_app/Fallout 4.app/Contents/MacOS/Fallout4" | grep -q "arm64"
file "$REPO_ROOT/build/verify_app/Fallout 4.app/Contents/MacOS/Fallout4SteamLauncher" | grep -q "arm64"
codesign --verify --deep --strict "$REPO_ROOT/build/verify_app/Fallout 4.app"

echo "==> [5/5] Building native AppKit MacFO4 Installer.app & testing PTY downloader..."
bash "$REPO_ROOT/installer/build_installer.sh" "$REPO_ROOT/build/verify_installer"
file "$REPO_ROOT/build/verify_installer/MacFO4 Installer.app/Contents/MacOS/MacFO4Installer" | grep -q "arm64"
codesign --verify --deep --strict "$REPO_ROOT/build/verify_installer/MacFO4 Installer.app"

python3 - "$REPO_ROOT/tools/download_progress.py" <<'PY'
import os, subprocess, sys, tempfile
dl_script = sys.argv[1]
mock = (
    "import sys\n"
    "sys.stdout.write(\"Logging in user 'u' to Steam Public...\\npassword: \"); sys.stdout.flush()\n"
    "sys.stdin.readline()\n"
    "sys.stdout.write(\"Two-factor code: \"); sys.stdout.flush()\n"
    "sys.stdin.readline()\n"
    "sys.stdout.write(\"Logged in OK\\nUpdate state (0x61) downloading, progress: 50.00 (512 / 1024)\\nDepot download complete : \\\"/tmp/d\\\"\\n\"); sys.stdout.flush()\n"
)
with tempfile.TemporaryDirectory() as td:
    ms = os.path.join(td, "mock.py")
    logp = os.path.join(td, "dl.log")
    open(ms, "w").write(mock)
    p = subprocess.Popen(
        [sys.executable, dl_script, "--mode", "steam", "--label", "Fallout 4", "--depots", "1", "--log", logp, "--", sys.executable, ms],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        env=dict(os.environ, MACFO4_GUI="1"), bufsize=1,
    )
    lines = []
    for ln in p.stdout:
        ln = ln.rstrip("\n")
        lines.append(ln)
        if ln.startswith("@@PROMPT password"):
            p.stdin.write("pw\n"); p.stdin.flush()
        elif ln.startswith("@@PROMPT steamguard"):
            p.stdin.write("12345\n"); p.stdin.flush()
    rc = p.wait(timeout=15)
    out = "\n".join(lines)
    assert rc == 0 and "@@PROMPT password" in out and "@@PROMPT steamguard" in out and "@@DL_PROGRESS 50" in out, out

    # Also verify --fail-on-depot-error catches 'Depot download failed' even if child exits 0
    ms_fail = os.path.join(td, "mock_fail.py")
    open(ms_fail, "w").write("import sys\nprint('Downloading depot 377162 (5 files, 100 MB) ...')\nprint('Depot download failed : No license')\n")
    p2 = subprocess.run(
        [sys.executable, dl_script, "--mode", "steam", "--label", "DL", "--depots", "1", "--fail-on-depot-error", "--log", logp, "--", sys.executable, ms_fail],
        capture_output=True, text=True, env=dict(os.environ, MACFO4_GUI="1"), timeout=15,
    )
    assert p2.returncode == 1 and "Fallout 4 Executable" in p2.stdout, (p2.returncode, p2.stdout)

    # Verify live disk-polling progress during silent steamcmd +download_depot transfer
    watch_root = os.path.join(td, "watch")
    depot_dir = os.path.join(watch_root, "steamapps", "content", "app_999999", "depot_999991")
    os.makedirs(depot_dir, exist_ok=True)
    ms_disk = os.path.join(td, "mock_disk.py")
    open(ms_disk, "w").write(
        "import os, sys, time\n"
        f"dd = {depot_dir!r}\n"
        "print('Downloading depot 999991 (2 files, 4 MB) ...', flush=True)\n"
        "with open(os.path.join(dd, 'Fallout4 - Textures1.ba2'), 'wb') as f:\n"
        "    for _ in range(4):\n"
        "        f.write(b'A' * (512 * 1024)); f.flush(); os.fsync(f.fileno()); time.sleep(0.35)\n"
        "print('Depot download complete : \"' + dd + '\" (manifest 7497069378349273908)', flush=True)\n"
    )
    p3 = subprocess.run(
        [sys.executable, dl_script, "--mode", "steam", "--label", "Base", "--depots", "1", "--app-id", "999999", "--watch-dir", watch_root, "--log", logp, "--", sys.executable, ms_disk],
        capture_output=True, text=True, env=dict(os.environ, MACFO4_GUI="1"), timeout=15,
    )
    assert p3.returncode == 0, p3.stderr
    assert "@@DL_DETAIL " in p3.stdout and "Fallout4 - Textures1.ba2" in p3.stdout and "/ 4.0 MB" in p3.stdout, p3.stdout
    assert any(ln.startswith("@@DL_PROGRESS ") and not ln.startswith("@@DL_PROGRESS -1") and not ln.startswith("@@DL_PROGRESS 0.0") and not ln.startswith("@@DL_PROGRESS 100.0") for ln in p3.stdout.splitlines()), p3.stdout
print("  PASS (download_progress.py PTY prompts, live disk-polled bytes/speed/ETA & error-detection verified)")
PY

echo "==> ALL 5 MACFO4 VERIFICATION STAGES PASSED!"
