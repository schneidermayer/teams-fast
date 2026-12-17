#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP_NAME="teams-fast"
# Keep bundle ID so existing Keychain grants stay valid across the rename.
BUNDLE_ID="com.inndevs.teams-lite"
INSTALL_DIR="$HOME/Applications"
DEST_APP="$INSTALL_DIR/${APP_NAME}.app"
LEGACY_APP="$INSTALL_DIR/teams-lite.app"

# Public Entra client ID only. Never embed a secret.
ENTRA_CLIENT_ID="${TEAMS_FAST_ENTRA_CLIENT_ID:-}"
if [[ -n "$ENTRA_CLIENT_ID" && ! "$ENTRA_CLIENT_ID" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]]; then
    echo "Error: TEAMS_FAST_ENTRA_CLIENT_ID must be an application ID in UUID format." >&2
    exit 1
fi

LATEST_TAG="$(git describe --tags --abbrev=0 2>/dev/null || true)"
if [[ -n "$LATEST_TAG" ]]; then
    TAG_BASE="${LATEST_TAG#v}"
    TAG_BASE="${TAG_BASE#V}"
    COMMITS_SINCE="$(git rev-list --count "${LATEST_TAG}..HEAD")"
    APP_VERSION="${TAG_BASE}-${COMMITS_SINCE}"
else
    COMMITS_SINCE="$(git rev-list --count HEAD)"
    APP_VERSION="0.0-${COMMITS_SINCE}"
fi

echo "Building ${APP_NAME} ${APP_VERSION} (release)..."
swift build -c release

BINARY_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "$BINARY_PATH" ]]; then
    echo "Error: release binary not found at $BINARY_PATH" >&2
    exit 1
fi

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

STAGE_APP="$STAGE_DIR/${APP_NAME}.app"
mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources"
cp "$BINARY_PATH" "$STAGE_APP/Contents/MacOS/${APP_NAME}"
chmod +x "$STAGE_APP/Contents/MacOS/${APP_NAME}"

ICON_PNG="$STAGE_DIR/AppIcon-1024.png"
ICONSET_DIR="$STAGE_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"
"$BINARY_PATH" --export-icon "$ICON_PNG"
for px in 16 32 128 256 512; do
    sips -z "$px" "$px" "$ICON_PNG" --out "$ICONSET_DIR/icon_${px}x${px}.png" >/dev/null
    px2=$((px * 2))
    sips -z "$px2" "$px2" "$ICON_PNG" --out "$ICONSET_DIR/icon_${px}x${px}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$STAGE_APP/Contents/Resources/AppIcon.icns"

cat > "$STAGE_APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${COMMITS_SINCE}</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>CFBundleURLName</key>
            <string>${BUNDLE_ID}.oauth</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>teamsfast</string>
                <string>teamslite</string>
            </array>
        </dict>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

if [[ -n "$ENTRA_CLIENT_ID" ]]; then
    plutil -insert TeamsFastEntraClientID -string "$ENTRA_CLIENT_ID" "$STAGE_APP/Contents/Info.plist"
fi

# Keychain recognizes signed updates by their designated requirement.
SIGNER="${TEAMS_FAST_SIGNING_IDENTITY:-}"
if [[ -z "$SIGNER" && -d "$DEST_APP" ]]; then
    SIGNER=$(codesign -dv --verbose=2 "$DEST_APP" 2>&1 | sed -n 's/^Authority=//p' | head -1 || true)
fi
if [[ -z "$SIGNER" ]]; then
    SIGNER=$(security find-identity -v -p codesigning | awk '
        /"Apple Development: / && !dev {dev = $2}
        /"Developer ID Application: / && !dist {dist = $2}
        END {print dev ? dev : dist}')
fi
if [[ -z "$SIGNER" ]]; then
    echo "No signing identity found. Keychain may ask again after each ad-hoc build." >&2
    SIGNER=-
fi
codesign --force --timestamp=none --sign "$SIGNER" "$STAGE_APP"
codesign --verify --strict "$STAGE_APP"

for proc in teams-lite "$APP_NAME"; do
    if pgrep -x "$proc" >/dev/null 2>&1; then
        osascript -e "tell application id \"${BUNDLE_ID}\" to quit" >/dev/null 2>&1 || true
        for _ in {1..15}; do
            if ! pgrep -x "$proc" >/dev/null 2>&1; then
                break
            fi
            sleep 0.2
        done
        if pgrep -x "$proc" >/dev/null 2>&1; then
            pkill -x "$proc" || true
            sleep 0.3
        fi
    fi
done

mkdir -p "$INSTALL_DIR"
rm -rf "$LEGACY_APP" "$DEST_APP"
mv "$STAGE_APP" "$DEST_APP"
touch "$DEST_APP"

open -g -a "$DEST_APP"
echo "Installed and launched ${DEST_APP} (${APP_NAME} ${APP_VERSION})"
