#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin ]]; then
    echo "ClockSaver must be built on macOS." >&2
    exit 1
fi
out="build/ClockSaver.saver"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources"
cp Info.plist "$out/Contents/Info.plist"
xcrun swiftc -O -parse-as-library -emit-object -module-name ClockSaver ClockSaver.swift -o build/ClockSaver.o
swift_lib="$(dirname "$(xcrun --find swiftc)")/../lib/swift/macosx"
xcrun clang -bundle build/ClockSaver.o -o "$out/Contents/MacOS/ClockSaver" \
    -framework ScreenSaver -framework AppKit -L "$swift_lib" -L /usr/lib/swift \
    -Wl,-rpath,/usr/lib/swift
codesign --force --sign - "$out"
echo "Built $out"
