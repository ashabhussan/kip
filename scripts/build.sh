#!/bin/zsh
# Builds dist/Perch.app, signed for this Mac only.
set -e
cd "${0:A:h}/.."
B=.build/app
swift build -c release --product Perch --scratch-path $B
APP=dist/Perch.app
mkdir -p $APP/Contents/MacOS
cp $B/release/Perch $APP/Contents/MacOS/Perch
cat > $APP/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Perch</string>
<key>CFBundleIdentifier</key><string>local.perch.app</string>
<key>CFBundleExecutable</key><string>Perch</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# The certificate from setup-signing.sh, or an unnamed signature when there is none.
ID=$(security find-identity -p codesigning | awk '/"Perch Local Signing"/{print $2; exit}')
[[ -n "$ID" ]] || echo "No signing certificate, so macOS will ask about the Plane token again. Run scripts/setup-signing.sh to stop that."
codesign --force --sign "${ID:--}" $APP
codesign --verify --strict $APP
echo "Built $PWD/$APP"
