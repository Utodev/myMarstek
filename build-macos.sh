#!/usr/bin/env bash
# Compila la versión macOS de myMarstek (Cocoa) y crea el paquete bin/macos/myMarstek.app.
# Debe ejecutarse EN un Mac (no se puede compilar para macOS desde WSL).
#
# Requisitos: Xcode Command Line Tools (xcode-select --install) y Lazarus 3+ con FPC
#   (https://www.lazarus-ide.org; lazbuild en el PATH o en /Applications/Lazarus/lazbuild).
#
# Uso:  ./build-macos.sh        (CPU del Mac: aarch64 en Apple Silicon, x86_64 en Intel)
#       MYMARSTEK_CPU=x86_64 ./build-macos.sh
set -euo pipefail
cd "$(dirname "$0")"

LAZBUILD="${LAZBUILD:-$(command -v lazbuild || echo /Applications/Lazarus/lazbuild)}"
CPU="${MYMARSTEK_CPU:-$(uname -m)}"
[ "$CPU" = "arm64" ] && CPU=aarch64

"$LAZBUILD" --bm=macOS --cpu="$CPU" --ws=cocoa "$@" myMarstek.lpi

APP=bin/macos/myMarstek.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp bin/macos/myMarstek "$APP/Contents/MacOS/myMarstek"
# icono: sips lee .ico; si falla, el paquete queda sin icono
sips -s format icns myMarstek.ico --out "$APP/Contents/Resources/myMarstek.icns" >/dev/null 2>&1 || true

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>myMarstek</string>
  <key>CFBundleDisplayName</key><string>myMarstek</string>
  <key>CFBundleIdentifier</key><string>com.mymarstek.app</string>
  <key>CFBundleExecutable</key><string>myMarstek</string>
  <key>CFBundleIconFile</key><string>myMarstek</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
EOF
# firma ad hoc (necesaria en Apple Silicon)
codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true
echo "OK: $(pwd)/$APP"
