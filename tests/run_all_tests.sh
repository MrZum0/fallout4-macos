#!/bin/bash
# End-to-end verification suite for MacFO4 on Apple Silicon macOS.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
CLANG="$(xcrun --sdk macosx --find clang)"

echo "==> [1/5] Rust acceleration core unit tests (cargo test)..."
cargo test --manifest-path "$REPO_ROOT/rust/f4_rust_core/Cargo.toml"
cargo build --release --manifest-path "$REPO_ROOT/rust/f4_rust_core/Cargo.toml"

echo "==> [2/5] Compiling & running native runtime + LIVE Metal GPU DXBC->MSL test..."
TMP_BIN="/tmp/macfo4_test_runtime"
"$CLANG" -target arm64-apple-macos14.0 -isysroot "$SDK" -O2 -fobjc-arc \
    -Wall -Wextra -Wno-deprecated-declarations \
    -I"$REPO_ROOT/include" -I"$REPO_ROOT/runtime/include" \
    "$REPO_ROOT/tests/test_runtime.m" \
    "$REPO_ROOT/runtime/src/f4_pe_loader.c" \
    "$REPO_ROOT/runtime/src/f4_win32_kernel.c" \
    "$REPO_ROOT/runtime/src/f4_win32_fs.c" \
    "$REPO_ROOT/runtime/src/f4_crt_shims.c" \
    "$REPO_ROOT/runtime/src/f4_steam.c" \
    "$REPO_ROOT/runtime/src/f4_xaudio2.c" \
    "$REPO_ROOT/runtime/src/f4_bink2.c" \
    "$REPO_ROOT/runtime/src/f4_gfsdk_nvapi.c" \
    "$REPO_ROOT/runtime/src/f4_d3d11_metal.m" \
    "$REPO_ROOT/runtime/src/f4_input.m" \
    "$REPO_ROOT/rust/f4_rust_core/target/release/libf4_rust_core.a" \
    -lz -lpthread \
    -framework Foundation -framework Metal -framework QuartzCore \
    -framework GameController -framework AudioToolbox \
    -o "$TMP_BIN"
"$TMP_BIN"
rm -f "$TMP_BIN"

echo "==> [3/5] Testing Steam Play (macfo4_proton) & DLC/BA2 Python tools..."
TMP_STEAM="$(mktemp -d /tmp/macfo4_steam_test.XXXXXX)"
python3 "$REPO_ROOT/tools/steam_play.py" install --steam-root "$TMP_STEAM" --app "/Applications/Fallout 4.app" --stub-manifest
test -x "$TMP_STEAM/compatibilitytools.d/macfo4_proton/macfo4-proton"
test -f "$TMP_STEAM/steamapps/appmanifest_377160.acf"
python3 "$REPO_ROOT/tools/steam_play.py" status --steam-root "$TMP_STEAM"
python3 "$REPO_ROOT/tools/steam_play.py" uninstall --steam-root "$TMP_STEAM"
rm -rf "$TMP_STEAM"

echo "==> [4/5] Building standalone Fallout 4.app & running --self-test..."
python3 "$REPO_ROOT/tools/build.py" --out-dir "$REPO_ROOT/build/verify_app"
"$REPO_ROOT/build/verify_app/Fallout 4.app/Contents/MacOS/Fallout4" --self-test
file "$REPO_ROOT/build/verify_app/Fallout 4.app/Contents/MacOS/Fallout4" | grep -q "arm64"
file "$REPO_ROOT/build/verify_app/Fallout 4.app/Contents/MacOS/Fallout4SteamLauncher" | grep -q "arm64"
codesign --verify --deep --strict "$REPO_ROOT/build/verify_app/Fallout 4.app"

echo "==> [5/5] Building MacFO4 Installer.app + MacFO4-Installer.dmg..."
bash "$REPO_ROOT/installer/build_installer.sh" "$REPO_ROOT/build/verify_installer" --dmg
file "$REPO_ROOT/build/verify_installer/MacFO4 Installer.app/Contents/MacOS/MacFO4Installer" | grep -q "arm64"
codesign --verify --deep --strict "$REPO_ROOT/build/verify_installer/MacFO4 Installer.app"
test -s "$REPO_ROOT/dist/MacFO4-Installer.dmg"

echo "==> ALL 5 MACFO4 VERIFICATION STAGES PASSED!"
