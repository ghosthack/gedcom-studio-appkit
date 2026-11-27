#!/bin/sh
# Builds dist/Gedcom Studio.app: the app and the gedcom-shell CLI/daemon side by side
# in Contents/MacOS (the app starts the daemon from there), the .icns rendered from
# the app's own AppIcon drawing, and SwiftPM resource bundles in Contents/Resources.
# Ad-hoc signed unless SIGN_IDENTITY is set.
#   scripts/build-app.sh            release build
#   CONFIG=debug scripts/build-app.sh
#   VERSION=1.2.0 SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh
set -eu
cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-release}"
VERSION="${VERSION:-0.1.0}"
SCRATCH="${SCRATCH:-.build-app}"
swift build -c "$CONFIG" --scratch-path "$SCRATCH" --product "Gedcom Studio"
swift build -c "$CONFIG" --scratch-path "$SCRATCH" --product gedcom-shell
BIN="$(swift build -c "$CONFIG" --scratch-path "$SCRATCH" --show-bin-path)"

APP="dist/Gedcom Studio.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Gedcom Studio" "$BIN/gedcom-shell" "$APP/Contents/MacOS/"
for b in "$BIN"/*.bundle; do [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"; done

# Record the SDK the binaries were really built against. SwiftPM links through clang with
# --sysroot, which doesn't read the SDK's version, so the linker stamps the deployment
# target (14.0) as the SDK too, and AppKit then gives the app the look of a macOS 14 app
# (no Liquid Glass). Signing below covers the rewritten binaries. (From microhm-appkit.)
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
for exe in "Gedcom Studio" gedcom-shell; do
  f="$APP/Contents/MacOS/$exe"
  vtool -set-build-version macos 14.0 "$SDK_VERSION" -replace -output "$f" "$f"
done

# the icon: AppIcon's Core Graphics drawing, at every iconset size
ICONSET="$(mktemp -d)/GedcomStudio.iconset"
"$BIN/Gedcom Studio" --render-iconset "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/GedcomStudio.icns"
rm -rf "$(dirname "$ICONSET")"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Gedcom Studio</string>
  <key>CFBundleDisplayName</key><string>Gedcom Studio</string>
  <key>CFBundleIdentifier</key><string>io.github.ghosthack.gedcomstudio.swift</string>
  <key>CFBundleExecutable</key><string>Gedcom Studio</string>
  <key>CFBundleIconFile</key><string>GedcomStudio</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.reference</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>GEDCOM family tree</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>CFBundleTypeExtensions</key><array><string>ged</string><string>GED</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Inside out: the helper executable, then the bundle. With a real identity, the hardened
# runtime and a secure timestamp, which notarization requires.
if [ -n "${SIGN_IDENTITY:-}" ]; then
  set -- --force --options runtime --timestamp --sign "$SIGN_IDENTITY"
else
  set -- --force --sign -
fi
codesign "$@" "$APP/Contents/MacOS/gedcom-shell" >/dev/null
codesign "$@" "$APP" >/dev/null
codesign --verify --strict --deep "$APP"
echo "$APP"
