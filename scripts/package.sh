#!/bin/bash
# Run on the Mac: bash scripts/package.sh
# Builds a release app bundle, gates on the checks, ad-hoc signs it, zips it, writes SHA-256 and
# BUILD-INFO.txt. Ad-hoc signing is NOT Developer ID and the result is NOT notarized.
# Nothing is uploaded, published, installed system-wide, or changed in security settings.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="2.0.0-beta4"
NAME="SayThis-${VERSION}-unnotarized"

[ ! -e dist ] || { echo "Refusing to overwrite dist"; exit 1; }

echo "== checks (must pass before packaging)"
swift build
swift run SayCoreCheck | tee /tmp/saythis-checks.txt | tail -3
grep -q "ALL PASS" /tmp/saythis-checks.txt

echo "== release build (universal if the toolchain allows)"
ARCHS="arm64 x86_64"
if swift build -c release --product SayThis --arch arm64 --arch x86_64; then
  BIN="$(swift build -c release --product SayThis --arch arm64 --arch x86_64 --show-bin-path)/SayThis"
else
  echo "Universal build failed; falling back to host architecture only"
  swift build -c release --product SayThis
  BIN="$(swift build -c release --product SayThis --show-bin-path)/SayThis"
  ARCHS="$(uname -m) (host only)"
fi
BUILT_ARCHS="$(lipo -archs "$BIN")"

echo "== icon"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s packaging/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) packaging/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done

echo "== bundle"
APP="dist/Say This.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SayThis"
cp packaging/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --verbose "$APP"

echo "== zip + checksum"
ditto -c -k --keepParent "$APP" "dist/${NAME}.zip"
(cd dist && shasum -a 256 "${NAME}.zip" > SHA256.txt)

cat > dist/BUILD-INFO.txt <<INFO
Say This ${VERSION}
Built:            $(date -u +"%Y-%m-%d %H:%M UTC") on macOS $(sw_vers -productVersion) ($(uname -m))
Swift:            $(swift --version 2>&1 | head -1)
Architectures:    ${BUILT_ARCHS} (requested: ${ARCHS})
Signing:          ad-hoc ("-"), NOT Developer ID
Notarized:        NO
Gatekeeper:       blocks first launch of a downloaded copy until Privacy & Security > Open Anyway
Checks:           $(tail -1 /tmp/saythis-checks.txt) (swift run SayCoreCheck, run before this build)
Tested on this Mac (fill in by hand after the validation checklist; leave blank if not done):
  - Intel launch:        NOT TESTED unless noted here
  - Apple silicon launch: NOT TESTED unless noted here
  - Live OpenAI audio:    NOT TESTED unless noted here
  - Skydive + AirPods:    NOT TESTED unless noted here
INFO

echo "Built: $(pwd)/dist/${NAME}.zip"
cat dist/SHA256.txt
