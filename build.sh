#!/usr/bin/env bash
# build.sh - build CardSweep.app and its release tarball (Xcode command line tools only, no packages).
# What:    swiftc -O, compiles the Icon Composer icon (Liquid Glass + .icns for older macOS), assembles build/CardSweep.app, signs it ad hoc, then makes
#          build/cardsweep-<version>-macos.tar.gz (the file the Homebrew formula downloads).
# Reads:   CardSweep.swift, main.swift, Info.plist, icon/CardSweep.icon (Icon Composer file, compiled with actool)
# Writes:  build/ (git-ignored)
# Deploy:  run by hand before a release; attach the tarball to the GitHub release and update the tap formula's sha256.
set -euo pipefail
cd "$(dirname "$0")"
version=$(sed -n 's/^let appVersion = "\(.*\)"/\1/p' CardSweep.swift)
app=build/CardSweep.app
rm -rf build && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -target arm64-apple-macos13.0 CardSweep.swift MCP.swift main.swift -o "$app/Contents/MacOS/cardsweep"
sed "s/VERSION/$version/g" Info.plist > "$app/Contents/Info.plist"
xcrun actool icon/CardSweep.icon --compile "$app/Contents/Resources" --platform macosx --minimum-deployment-target 13.0 \
  --app-icon CardSweep --output-partial-info-plist build/icon-info.plist >/dev/null
codesign --force --sign - "$app"
tar -C build -czf "build/cardsweep-$version-macos.tar.gz" CardSweep.app
shasum -a 256 "build/cardsweep-$version-macos.tar.gz"
