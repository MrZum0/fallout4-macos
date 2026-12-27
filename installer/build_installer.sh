#!/bin/bash
# Builds "MacFO4 Installer.app" (native Apple Silicon macOS 14+ SwiftUI Builder & Installer,
# modeled after MrZum0/fnv-psp's dark-mode NavigationSplitView Builder UI)
# and optionally packages "MacFO4-Installer.dmg" + SHA-256 checksum.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="${1:-$REPO_ROOT/build}"
MAKE_DMG="${2:-}"
APP_NAME="MacFO4 Installer"
APP_BUNDLE="$OUT_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
PAYLOAD="$RESOURCES/macfo4"

if [[ "$(uname -sm)" != "Darwin arm64" ]]; then
    echo "error: MacFO4 Installer requires Apple Silicon macOS (arm64)." >&2
    exit 1
fi

DEPLOY_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/macfo4-installer-build.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "==> Compiling MacFO4 Installer icon..."
python3 "$REPO_ROOT/tools/app_icon.py" \
    "$REPO_ROOT/macos/Assets/AppIcon-Installer.png" \
    "$TMP_DIR/AppIcon.icns"

echo "==> Compiling SwiftUI MacFO4 Installer (arm64, macOS ${DEPLOY_TARGET}+)..."
swiftc \
    -O \
    -swift-version 5 \
    -target "arm64-apple-macosx${DEPLOY_TARGET}" \
    -framework SwiftUI \
    -framework AppKit \
    -framework Foundation \
    -framework UniformTypeIdentifiers \
    "$SCRIPT_DIR/Sources/Models.swift" \
    "$SCRIPT_DIR/Sources/Components.swift" \
    "$SCRIPT_DIR/Sources/PipelineRunner.swift" \
    "$SCRIPT_DIR/Sources/ContentView.swift" \
    "$SCRIPT_DIR/Sources/AppMain.swift" \
    -o "$TMP_DIR/MacFO4Installer"

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES" "$PAYLOAD"

cp "$TMP_DIR/MacFO4Installer" "$MACOS_DIR/MacFO4Installer"
chmod 755 "$MACOS_DIR/MacFO4Installer"
cp "$TMP_DIR/AppIcon.icns" "$RESOURCES/AppIcon.icns"

# Bundle self-contained MacFO4 source payload required by quick-install.sh & GUI tools
cp "$REPO_ROOT/quick-install.sh" "$PAYLOAD/quick-install.sh"
chmod 755 "$PAYLOAD/quick-install.sh"
for f in LICENSE README.md; do
    [[ -f "$REPO_ROOT/$f" ]] && cp "$REPO_ROOT/$f" "$PAYLOAD/$f"
done
for d in include runtime macos tools rust docs; do
    if [[ -d "$REPO_ROOT/$d" ]]; then
        rsync -a --exclude '.git' --exclude '__pycache__' --exclude '*.pyc' \
            --exclude '.DS_Store' --exclude 'target' \
            "$REPO_ROOT/$d/" "$PAYLOAD/$d/"
    fi
done

COMMIT_FULL="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo 'dev')"
COMMIT_SHA="$(git -C "$REPO_ROOT" rev-parse --short=7 HEAD 2>/dev/null || echo 'dev')"

cat >"$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>MacFO4 Installer</string>
	<key>CFBundleExecutable</key>
	<string>MacFO4Installer</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>dev.macfo4.installer</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>MacFO4 Installer</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.2.0</string>
	<key>CFBundleVersion</key>
	<string>${COMMIT_SHA}</string>
	<key>MacFO4CommitSHA</key>
	<string>${COMMIT_FULL}</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.utilities</string>
	<key>LSMinimumSystemVersion</key>
	<string>${DEPLOY_TARGET}</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
</dict>
</plist>
PLIST

printf 'APPL????' >"$CONTENTS/PkgInfo"

echo "==> Ad-hoc signing $APP_BUNDLE..."
xattr -cr "$APP_BUNDLE" 2>/dev/null || true
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
echo "==> Built: $APP_BUNDLE"

if [[ "$MAKE_DMG" == "--dmg" ]]; then
    DIST_DIR="$REPO_ROOT/dist"
    mkdir -p "$DIST_DIR"
    STAGE="$TMP_DIR/dmg_stage"
    mkdir -p "$STAGE"
    cp -R "$APP_BUNDLE" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -volname "MacFO4 Installer" -srcfolder "$STAGE" -ov -format UDZO "$DIST_DIR/MacFO4-Installer.dmg"
    (cd "$DIST_DIR" && shasum -a 256 MacFO4-Installer.dmg > MacFO4-Installer.dmg.sha256)
    cat "$DIST_DIR/MacFO4-Installer.dmg.sha256"
fi
