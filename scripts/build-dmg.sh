#!/usr/bin/env bash
# Builds MyMdApp (Release, arm64, ad-hoc signed) and packages it into a DMG
# with an /Applications symlink. Result: dist/MyMdApp-<version>-arm64.dmg

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="MyMdApp"
SCHEME="MyMdApp"
CONFIGURATION="Release"
DERIVED_DATA="$ROOT/build"
APP_PATH="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"
DIST_DIR="$ROOT/dist"
STAGING_DIR="$ROOT/build/dmg-staging"

if [[ "${1:-}" != "--skip-build" ]]; then
    if [[ ! -d "$ROOT/$APP_NAME.xcodeproj" ]] && command -v xcodegen >/dev/null 2>&1; then
        echo "==> Generating Xcode project"
        xcodegen generate --spec "$ROOT/project.yml" --project "$ROOT"
    fi

    echo "==> Building $SCHEME ($CONFIGURATION)"
    xcodebuild \
        -project "$ROOT/$APP_NAME.xcodeproj" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -derivedDataPath "$DERIVED_DATA" \
        build 2>&1 | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" | grep -v "DVTPlugIn\|CoreSimulator\|iOSSimulator\|Metadata extraction" || true
fi

if [[ ! -d "$APP_PATH" ]]; then
    echo "error: $APP_PATH not found" >&2
    exit 1
fi

echo "==> Verifying bundle"
codesign --verify --deep --strict "$APP_PATH"
codesign -dv --verbose=2 "$APP_PATH" 2>&1 | grep -E "Identifier=|Signature=|TeamIdentifier=" || true

ARCHS="$(lipo -archs "$APP_PATH/Contents/MacOS/$APP_NAME")"
if [[ "$ARCHS" != "arm64" ]]; then
    echo "error: expected arm64 binary, got: $ARCHS" >&2
    exit 1
fi
if [[ ! -f "$APP_PATH/Contents/Resources/web/index.html" ]]; then
    echo "error: web preview resources missing from bundle" >&2
    exit 1
fi
for framework in MarkdownEngine MarkdownEngineCore MarkdownEngineLatex; do
    if [[ ! -d "$APP_PATH/Contents/Frameworks/$framework.framework" ]]; then
        echo "error: $framework.framework missing from bundle" >&2
        exit 1
    fi
done
QUICKLOOK_APPEX="$APP_PATH/Contents/PlugIns/MyMdAppQuickLook.appex"
if [[ ! -f "$QUICKLOOK_APPEX/Contents/Info.plist" || ! -f "$QUICKLOOK_APPEX/Contents/Resources/web/index.html" ]]; then
    echo "error: Quick Look extension missing or incomplete in bundle" >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
DMG_NAME="$APP_NAME-$VERSION-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"

echo "==> Preparing DMG staging"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR" "$DIST_DIR"
ditto "$APP_PATH" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Building $DMG_PATH"
rm -f "$DMG_PATH"
create_dmg() {
    diskutil image create from "$STAGING_DIR" \
        --volumeName "$APP_NAME" \
        --format UDZO \
        "$DMG_PATH" >/dev/null 2>&1
}

create_dmg_hdiutil() {
    # Fallback for diskutil failures (error 156) on bundles with embedded extensions.
    hdiutil create -srcfolder "$STAGING_DIR" -volname "$APP_NAME" -format UDZO -ov "$DMG_PATH" >/dev/null 2>&1
}

if ! create_dmg; then
    sleep 2
    rm -f "$DMG_PATH"
    if ! create_dmg; then
        rm -f "$DMG_PATH"
        if ! create_dmg_hdiutil; then
            rm -f "$DMG_PATH"
            # Final attempt with visible output for diagnostics.
            hdiutil create -srcfolder "$STAGING_DIR" -volname "$APP_NAME" -format UDZO "$DMG_PATH"
            exit 1
        fi
    fi
fi

rm -rf "$STAGING_DIR"

echo "==> Verifying DMG"
hdiutil verify "$DMG_PATH" >/dev/null
ls -lh "$DMG_PATH"
shasum -a 256 "$DMG_PATH"
echo "Done: $DMG_PATH"
