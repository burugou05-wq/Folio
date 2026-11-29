#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Folio"
BUNDLE_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$ROOT_DIR/.build/AppIcon.iconset"

if [[ -f "$ROOT_DIR/scripts/google-oauth.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$ROOT_DIR/scripts/google-oauth.env"
  set +a
fi

FOLIO_GOOGLE_CLIENT_ID="${FOLIO_GOOGLE_CLIENT_ID:-}"
FOLIO_GOOGLE_CLIENT_SECRET="${FOLIO_GOOGLE_CLIENT_SECRET:-}"

cd "$ROOT_DIR"

echo "==> Building release binaries for Apple Silicon (arm64) and Intel (x86_64)..."
swift build -c release --arch arm64 --product Folio
swift build -c release --arch x86_64 --product Folio

ARM64_BIN="$ROOT_DIR/.build/arm64-apple-macosx/release/Folio"
X86_64_BIN="$ROOT_DIR/.build/x86_64-apple-macosx/release/Folio"
UNIVERSAL_BIN="$ROOT_DIR/.build/Folio-universal"

if [[ ! -f "$ARM64_BIN" || ! -f "$X86_64_BIN" ]]; then
  echo "Expected arm64 and x86_64 binaries not found" >&2
  exit 1
fi

echo "==> Creating Universal binary with lipo..."
lipo -create "$ARM64_BIN" "$X86_64_BIN" -output "$UNIVERSAL_BIN"
lipo -info "$UNIVERSAL_BIN"

echo "==> Generating AppIcon.icns..."
rm -rf "$ICONSET_DIR"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"

echo "==> Assembling .app bundle at $BUNDLE_DIR..."
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$UNIVERSAL_BIN" "$MACOS_DIR/Folio"
chmod +x "$MACOS_DIR/Folio"
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/PkgInfo" <<'EOF'
APPL????
EOF

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ja</string>
    <key>CFBundleDisplayName</key>
    <string>Folio</string>
    <key>CFBundleExecutable</key>
    <string>Folio</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.folio.IllustrationManager</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Folio</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.10</string>
    <key>CFBundleVersion</key>
    <string>18</string>
    <key>FolioGoogleClientID</key>
    <string>${FOLIO_GOOGLE_CLIENT_ID}</string>
    <key>FolioGoogleClientSecret</key>
    <string>${FOLIO_GOOGLE_CLIENT_SECRET}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.graphics-design</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "==> Applying ad-hoc signature..."
codesign --force --deep --sign - "$BUNDLE_DIR"

echo "==> Done: $BUNDLE_DIR"
