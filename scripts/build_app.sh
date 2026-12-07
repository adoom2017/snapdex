#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
FORCE_ADHOC=0
REQUIRE_OFFICIAL_SIGN=0
CREATE_DMG=1
DO_NOTARIZE=0

usage() {
    cat << 'USAGE'
Usage: ./scripts/build_app.sh [options]

Options:
  --sign <identity>          Codesign identity (SHA-1, certificate name, or "-" for ad-hoc).
                             Defaults to auto-detecting "Developer ID Application" in keychain.
  --adhoc                    Force ad-hoc signing ("-").
  --require-official-sign    Fail if no Developer ID Application identity is found.
  --no-dmg                   Skip DMG packaging; only build & sign build/Snapdex.app.
  --notarize                 Submit the signed DMG to Apple notarization & staple ticket.
  --notary-profile <name>    Keychain profile name for `xcrun notarytool` (or set NOTARY_PROFILE).
  --version <x.y.z>          Bundle short version string (default: 1.0.0 or APP_VERSION).
  --build-number <n>         Bundle version / build number (default: 1 or BUILD_NUMBER).
  -h, --help                 Show this help message.
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --sign)
            SIGN_IDENTITY="${2:-}"
            shift 2
            ;;
        --adhoc)
            FORCE_ADHOC=1
            shift
            ;;
        --require-official-sign)
            REQUIRE_OFFICIAL_SIGN=1
            shift
            ;;
        --no-dmg)
            CREATE_DMG=0
            shift
            ;;
        --notarize)
            DO_NOTARIZE=1
            shift
            ;;
        --notary-profile)
            NOTARY_PROFILE="${2:-}"
            DO_NOTARIZE=1
            shift 2
            ;;
        --version)
            APP_VERSION="${2:-}"
            shift 2
            ;;
        --build-number)
            BUILD_NUMBER="${2:-}"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

resolve_signing_identity() {
    if [[ "$FORCE_ADHOC" -eq 1 || "$SIGN_IDENTITY" == "-" ]]; then
        echo "-"
        return 0
    fi

    if [[ -n "$SIGN_IDENTITY" ]]; then
        echo "$SIGN_IDENTITY"
        return 0
    fi

    # Extract the 40-char SHA-1 hash of the first Developer ID Application certificate
    # so duplicate keychain entries never trigger an "ambiguous" codesign error.
    local sha1
    sha1="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep "Developer ID Application:" \
        | head -n 1 \
        | sed -E 's/^[[:space:]]*[0-9]+\)[[:space:]]*([A-Fa-f0-9]{40}).*/\1/' || true)"

    if [[ -n "$sha1" ]]; then
        echo "$sha1"
        return 0
    fi

    if [[ "$REQUIRE_OFFICIAL_SIGN" -eq 1 ]]; then
        echo "Error: No 'Developer ID Application' certificate found in keychain." >&2
        exit 1
    fi

    echo "Warning: No 'Developer ID Application' certificate found; falling back to ad-hoc signing (-)." >&2
    echo "-"
}

RESOLVED_SIGN_ID="$(resolve_signing_identity)"
IS_OFFICIAL_SIGN=0
if [[ "$RESOLVED_SIGN_ID" != "-" ]]; then
    IS_OFFICIAL_SIGN=1
fi

echo "[1/6] Building SnapdexApp in release configuration..."
swift build -c release --product SnapdexApp

echo "[2/6] Generating AppIcon.icns..."
swift scripts/generate_icon.swift

APP_DIR="$ROOT_DIR/build/Snapdex.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ENTITLEMENTS_PATH="$ROOT_DIR/Resources/Snapdex.entitlements"
DMG_STAGING_DIR="$ROOT_DIR/build/dmg-staging"
DMG_PATH="$ROOT_DIR/build/Snapdex-${APP_VERSION}.dmg"

rm -rf "$APP_DIR" "$DMG_STAGING_DIR" "$DMG_PATH"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

BIN_PATH="$(swift build -c release --show-bin-path)/SnapdexApp"
cp "$BIN_PATH" "$MACOS_DIR/SnapdexApp"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

echo "[3/6] Writing Info.plist (version ${APP_VERSION}, build ${BUILD_NUMBER})..."
cat > "$CONTENTS_DIR/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>瞬索 Snapdex</string>
    <key>CFBundleExecutable</key>
    <string>SnapdexApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.snapdex.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Snapdex</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "[4/6] Signing build/Snapdex.app..."
if [[ "$IS_OFFICIAL_SIGN" -eq 1 ]]; then
    echo "Using official Developer ID identity: $RESOLVED_SIGN_ID (Hardened Runtime + Timestamp)"
    codesign --force --deep \
        --options runtime \
        --timestamp \
        --entitlements "$ENTITLEMENTS_PATH" \
        --sign "$RESOLVED_SIGN_ID" \
        "$APP_DIR"
else
    echo "Using ad-hoc signing (-)"
    codesign --force --deep --sign - "$APP_DIR"
fi

echo "Verifying app signature..."
codesign --verify --deep --strict --verbose=2 "$APP_DIR"
codesign -dvv "$APP_DIR" 2>&1 | grep -E "^(Identifier|Authority|TeamIdentifier|Timestamp|CodeDirectory.*flags=)" || true

if [[ "$CREATE_DMG" -eq 1 ]]; then
    echo "[5/6] Packaging DMG at $DMG_PATH..."
    mkdir -p "$DMG_STAGING_DIR"
    # Use ditto to preserve extended attributes and code signatures
    ditto "$APP_DIR" "$DMG_STAGING_DIR/Snapdex.app"

    DMG_CREATED=0
    if command -v create-dmg >/dev/null 2>&1; then
        set +e
        create-dmg \
            --volname "Snapdex" \
            --volicon "$ROOT_DIR/Resources/AppIcon.icns" \
            --window-pos 200 120 \
            --window-size 600 400 \
            --icon-size 100 \
            --icon "Snapdex.app" 160 190 \
            --hide-extension "Snapdex.app" \
            --app-drop-link 440 190 \
            --no-internet-enable \
            "$DMG_PATH" \
            "$DMG_STAGING_DIR"
        CREATE_DMG_STATUS=$?
        set -e
        if [[ "$CREATE_DMG_STATUS" -eq 0 && -f "$DMG_PATH" ]]; then
            DMG_CREATED=1
        else
            echo "Warning: create-dmg exited with status $CREATE_DMG_STATUS; falling back to hdiutil..." >&2
            rm -f "$DMG_PATH"
        fi
    fi

    if [[ "$DMG_CREATED" -eq 0 ]]; then
        ln -s /Applications "$DMG_STAGING_DIR/Applications"
        hdiutil create \
            -volname "Snapdex" \
            -srcfolder "$DMG_STAGING_DIR" \
            -ov \
            -format UDZO \
            -imagekey zlib-level=9 \
            "$DMG_PATH"
    fi

    rm -rf "$DMG_STAGING_DIR"

    if [[ "$IS_OFFICIAL_SIGN" -eq 1 ]]; then
        echo "Signing DMG with Developer ID..."
        codesign --force --timestamp --sign "$RESOLVED_SIGN_ID" "$DMG_PATH"
        codesign --verify --verbose=2 "$DMG_PATH"
    fi

    echo "Verifying DMG integrity..."
    hdiutil verify "$DMG_PATH"

    DMG_SIZE="$(du -sh "$DMG_PATH" | awk '{print $1}')"
    DMG_SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
    echo "DMG ready: $DMG_PATH ($DMG_SIZE, sha256: $DMG_SHA256)"
else
    echo "[5/6] Skipping DMG creation (--no-dmg)."
fi

if [[ "$DO_NOTARIZE" -eq 1 ]]; then
    echo "[6/6] Submitting DMG for Apple notarization..."
    if [[ "$CREATE_DMG" -eq 0 ]]; then
        echo "Error: --notarize requires DMG output (do not pass --no-dmg)." >&2
        exit 1
    fi
    if [[ "$IS_OFFICIAL_SIGN" -eq 0 ]]; then
        echo "Error: Apple notarization requires official Developer ID signing." >&2
        exit 1
    fi
    if [[ -z "$NOTARY_PROFILE" ]]; then
        echo "Error: Specify --notary-profile <profile> or NOTARY_PROFILE env var." >&2
        exit 1
    fi

    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
else
    echo "[6/6] Notarization skipped (pass --notarize --notary-profile <name> to enable)."
fi

echo "Build complete:"
echo "  App: $APP_DIR"
if [[ "$CREATE_DMG" -eq 1 ]]; then
    echo "  DMG: $DMG_PATH"
fi
