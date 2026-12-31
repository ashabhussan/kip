#!/bin/zsh
# Builds dist/Kip-<version>.dmg for a release. Use: scripts/package.sh 1.2.3
set -e
cd "${0:A:h}/.."
[[ $1 =~ '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$' ]] || { echo "Give a version such as 1.2.3 or 1.2.3-beta.1"; exit 1; }
VERSION=$1 UNIVERSAL=1 ./scripts/build.sh
D=.build/dmg
rm -rf $D; mkdir -p $D
cp -R dist/Kip.app $D/
ln -s /Applications $D/Applications
hdiutil create -quiet -ov -volname Kip -srcfolder $D -format UDZO dist/Kip-$1.dmg
(cd dist && shasum -a 256 Kip-$1.dmg | tee Kip-$1.dmg.sha256)
