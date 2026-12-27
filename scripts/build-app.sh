#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

APP_NAME="Vitals"
BUILD_DIR="$REPO_ROOT/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
INFO_PLIST="$CONTENTS_DIR/Info.plist"
ICON_SRC="$REPO_ROOT/Resources/AppIcon.icns"
EXECUTABLE_SRC="$REPO_ROOT/.build/release/VitalsApp"
EXECUTABLE_DST="$MACOS_DIR/$APP_NAME"

SWIFT_BUILD_ARGS=(-c release)

if [[ -n "${VITALS_SWIFT_BUILD_FLAGS:-}" ]]; then
    read -r -a EXTRA_ENV_FLAGS <<< "$VITALS_SWIFT_BUILD_FLAGS"
    SWIFT_BUILD_ARGS+=(${EXTRA_ENV_FLAGS[@]+"${EXTRA_ENV_FLAGS[@]}"})
fi

for arg in "$@"; do
    case "$arg" in
        --disable-sandbox)
            SWIFT_BUILD_ARGS+=(--disable-sandbox)
            ;;
        -h|--help)
            echo "Usage: $0 [--disable-sandbox]"
            echo "Optional env var: VITALS_SWIFT_BUILD_FLAGS"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--disable-sandbox]" >&2
            exit 1
            ;;
    esac
done

echo "Building $APP_NAME (release)..."
(cd "$REPO_ROOT" && swift build "${SWIFT_BUILD_ARGS[@]}")

if [[ ! -f "$EXECUTABLE_SRC" ]]; then
    echo "Error: expected release binary not found at $EXECUTABLE_SRC" >&2
    exit 1
fi

echo "Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE_SRC" "$EXECUTABLE_DST"
chmod +x "$EXECUTABLE_DST"

if [[ -f "$ICON_SRC" ]]; then
    cp "$ICON_SRC" "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$INFO_PLIST" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Vitals</string>
    <key>CFBundleDisplayName</key>
    <string>Vitals</string>
    <key>CFBundleIdentifier</key>
    <string>local.vitals.app</string>
    <key>CFBundleExecutable</key>
    <string>Vitals</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "Validating Info.plist..."
plutil -lint "$INFO_PLIST"

echo "Signing $APP_BUNDLE (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Verifying code signature..."
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Done: $APP_BUNDLE"
