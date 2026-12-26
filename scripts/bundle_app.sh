#!/bin/bash
set -eu

# Zenith macOS Application Bundler
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$PROJECT_ROOT/.build/release"
DESTINATION="$PROJECT_ROOT/Zenith.app"
# Assemble the already built release into an isolated, unregistered bundle for CI and local checks.
if [ "${1:-}" = "--verify" ]; then
    APP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/zenith-verify.XXXXXXXX")/Zenith.app"
elif [ "$#" -ne 0 ]; then
    echo "usage: $0 [--verify]" >&2
    exit 1
fi

# The version is declared once, in ZenithVersion.swift.
VERSION_FILE="$PROJECT_ROOT/Sources/ZenithCore/Models/ZenithVersion.swift"
VERSION="$(sed -n 's/.*current = "\(.*\)".*/\1/p' "$VERSION_FILE")"
BUILD="$(sed -n 's/.*build = "\(.*\)".*/\1/p' "$VERSION_FILE")"
if [ -z "$VERSION" ] || [ -z "$BUILD" ]; then
    echo "error: could not read the version from $VERSION_FILE" >&2
    exit 1
fi

cd "$PROJECT_ROOT"
if [ "${1:-}" != "--verify" ]; then
    echo "==> Building Zenith in Release configuration..."
    swift build -c release
fi

# A failed rebuild may leave an older executable in the products directory.
# Reject that product before stamping Info.plist or replacing the local bundle.
EXECUTABLE="$BUILD_DIR/Zenith"
if [ ! -f "$EXECUTABLE" ]; then EXECUTABLE="$BUILD_DIR/ZenithApp"; fi
if [ ! -x "$EXECUTABLE" ] || ! reported="$("$EXECUTABLE" --version)" || [ "$reported" != "Zenith $VERSION" ]; then
    echo "error: executable version mismatch, expected Zenith $VERSION. Rebuild release." >&2
    exit 1
fi
if [ "${1:-}" != "--verify" ]; then
    # Stage the complete signed app before touching the previous local copy.
    STAGING="$(mktemp -d "$PROJECT_ROOT/.build/zenith-bundle.XXXXXXXX")"
    APP_DIR="$STAGING/Zenith.app"
    cleanup_bundle_stage() {
        # Leave the backup recoverable if promotion and rollback both failed.
        if [ -e "$STAGING/previous.app" ] || [ -L "$STAGING/previous.app" ]; then
            echo "Previous copy preserved in $STAGING/previous.app" >&2
        else
            rm -rf "$STAGING"
        fi
    }
    trap cleanup_bundle_stage EXIT
fi
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Constructing Zenith.app bundle structure..."
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
echo "==> Copying binary..."
cp "$EXECUTABLE" "$MACOS_DIR/Zenith"
chmod +x "$MACOS_DIR/Zenith"

# The Now Playing adapter is loaded by /usr/bin/perl, never by Zenith itself (see Sources/ZenithNowPlayingAdapter).
echo "==> Copying the Now Playing adapter..."
ADAPTER_NAME="libZenithNowPlayingAdapter.dylib"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
if [ ! -f "$BUILD_DIR/$ADAPTER_NAME" ]; then
    echo "error: $BUILD_DIR/$ADAPTER_NAME was not built" >&2
    exit 1
fi
mkdir -p "$FRAMEWORKS_DIR"
cp "$BUILD_DIR/$ADAPTER_NAME" "$FRAMEWORKS_DIR/$ADAPTER_NAME"

echo "==> Copying Zenith AppIcon.icns..."
if [ -f "$PROJECT_ROOT/AppIcon.icns" ]; then
    cp "$PROJECT_ROOT/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

echo "==> Copying localizations (Localization/*.lproj)..."
for lproj in "$PROJECT_ROOT"/Localization/*.lproj; do
    [ -d "$lproj" ] && cp -R "$lproj" "$RESOURCES_DIR/"
done

echo "==> Generating Info.plist for Zenith..."
cat << 'EOF' > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Zenith</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>vi</string>
        <string>zh-Hans</string>
        <string>ja</string>
        <string>ko</string>
        <string>fr</string>
        <string>de</string>
        <string>es</string>
    </array>
    <key>CFBundleIdentifier</key>
    <string>com.zenith.workspace</string>
    <key>CFBundleName</key>
    <string>Zenith</string>
    <key>CFBundleDisplayName</key>
    <string>Zenith</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.1.0</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSMinimumSystemVersion</key>
    <string>27.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPhotoLibraryUsageDescription</key>
    <string>Zenith reads your photos on this Mac to find duplicate images when you select Apple Photos in Clean Photos.</string>
    <key>PHPhotoLibraryPreventAutomaticLimitedAccessAlert</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Zenith uses Apple Events to see what Music and Spotify are playing, to control playback from the Dynamic Island, and to ask Finder to move to the Trash a leftover folder that macOS does not let other apps move.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Zenith records your microphone into a screen recording, only when you turn on Microphone in the recording bar.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Zenith shows your next calendar event in the Dynamic Island when you turn on the Calendar widget. Events are only read on this Mac.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>Zenith shows your next calendar event in the Dynamic Island when you turn on the Calendar widget. Events are only read on this Mac.</string>
</dict>
</plist>
EOF

echo "==> Stamping version $VERSION (build $BUILD)..."
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$CONTENTS_DIR/Info.plist"

"$SCRIPT_DIR/verify_deployment_target.sh" "$APP_DIR"
if [ "${1:-}" = "--verify" ]; then
    echo "==> Verified unsigned test bundle: $APP_DIR"
    exit 0
fi

# "Zenith Local Signing" (scripts/setup_signing.sh) if this Mac has it, so permissions survive rebuilds; ad hoc otherwise.
# Signs the adapter library first (perl refuses to load it unsigned), then the app, and verifies both.
"$SCRIPT_DIR/sign_app.sh" "$APP_DIR"

if [ -e "$DESTINATION" ] || [ -L "$DESTINATION" ]; then
    mv "$DESTINATION" "$STAGING/previous.app"
fi
if ! mv "$APP_DIR" "$DESTINATION"; then
    if [ -e "$STAGING/previous.app" ] || [ -L "$STAGING/previous.app" ]; then
        mv "$STAGING/previous.app" "$DESTINATION"
    fi
    exit 1
fi
APP_DIR="$DESTINATION"
rm -rf "$STAGING/previous.app"

echo "==> Registering with macOS LaunchServices & refreshing icon cache..."
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" || true
touch "$APP_DIR"

echo "==> Zenith.app created successfully at: $APP_DIR"
echo "==> You can now launch it via: open Zenith.app"
