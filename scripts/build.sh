#!/bin/zsh
# Builds dist/Kip.app.
set -e
cd "${0:A:h}/.."
# VERSION=1.2.3 sets the version. UNIVERSAL=1 builds for Apple silicon and Intel.
VERSION=${VERSION:-0.0.0}
B=.build/app
OUT=dist/Kip.app
APP=.build/Kip.app  # Moved to dist at the end, so a failed build keeps the app you have.
rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
if [[ -n $UNIVERSAL ]]; then
  for A in arm64 x86_64; do swift build -c release --product Kip --scratch-path $B-$A --triple $A-apple-macosx14.0; done
  lipo -create $B-{arm64,x86_64}/release/Kip -output $APP/Contents/MacOS/Kip
else
  swift build -c release --product Kip --scratch-path $B
  cp $B/release/Kip $APP/Contents/MacOS/Kip
fi

# Debug details include folder names from the Mac that built it.
strip -S $APP/Contents/MacOS/Kip

# The app draws its own icon.
ICONS=.build/Kip.iconset
rm -rf $ICONS; mkdir -p $ICONS
$APP/Contents/MacOS/Kip --icon .build/icon.png
for S in 16 32 128 256 512; do
  sips -z $S $S .build/icon.png --out $ICONS/icon_${S}x$S.png >/dev/null
  sips -z $((S * 2)) $((S * 2)) .build/icon.png --out $ICONS/icon_${S}x$S@2x.png >/dev/null
done
iconutil -c icns $ICONS -o $APP/Contents/Resources/Kip.icns

cat > $APP/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Kip</string>
<key>CFBundleIdentifier</key><string>io.github.ashabhussan.kip</string>
<key>CFBundleExecutable</key><string>Kip</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${VERSION%%-*}</string>
<key>CFBundleVersion</key><string>${VERSION%%-*}</string>
<key>CFBundleIconFile</key><string>Kip</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# The certificate from setup-signing.sh, or an unnamed signature when there is none.
ID=$(security find-identity -p codesigning | awk '/"Kip Local Signing"/{print $2; exit}')
# The hardened runtime stops other programs loading code into Kip to read its token.
codesign --force --options runtime --sign "${ID:--}" $APP
codesign --verify --strict $APP
mkdir -p dist
rm -rf $OUT
mv $APP $OUT
echo "Built $PWD/$OUT"
echo "If Plane is connected, macOS will ask once to let this build read the token. Choose Always Allow."
