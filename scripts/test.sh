#!/bin/zsh
# Runs the tests. Without full Xcode, Swift needs to be told where the Testing framework is.
set -e
cd "${0:A:h}/.."
D="$(xcode-select -p)/Library/Developer"
F="$D/Frameworks"
if [[ -d "$F/Testing.framework" ]]; then
  exec swift test -Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" \
    -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
fi
exec swift test "$@"
