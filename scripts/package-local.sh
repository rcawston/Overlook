#!/bin/bash
# Personal builds only. Public releases need Developer ID signing and notarization.
set -euo pipefail
cd "$(dirname "$0")/.."
build="$PWD/.build/local-package"
mkdir -p "$build"
stage=$(mktemp -d "$build/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

# Ad hoc signatures have no Team ID for the embedded frameworks.
# Keep this exception out of the project's Developer ID entitlements.
entitlements="$stage/Local.entitlements"
cp Overlook/Overlook.entitlements "$entitlements"
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.cs.disable-library-validation bool true' "$entitlements"

xcodebuild -project Overlook.xcodeproj -scheme Overlook -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$build/DerivedData" \
    -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_ENTITLEMENTS="$entitlements" \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO ENABLE_HARDENED_RUNTIME=YES build

app="$build/DerivedData/Build/Products/Release/Overlook.app"
codesign --verify --deep --strict --verbose=2 "$app"
for binary in "$app/Contents/MacOS/Overlook" \
              "$app/Contents/Frameworks/WebRTC.framework/WebRTC" \
              "$app/Contents/Frameworks/Sparkle.framework/Sparkle"; do
    architectures=$(lipo -archs "$binary")
    for arch in arm64 x86_64; do
        if [[ " $architectures " != *" $arch "* ]]; then
            echo "Missing $arch in $binary" >&2
            exit 1
        fi
    done
done

mkdir "$stage/image"
ditto "$app" "$stage/image/Overlook.app"
ln -s /Applications "$stage/image/Applications"
dmg="$PWD/.build/Overlook-Local-$(date +%Y%m%d-%H%M%S).dmg"
hdiutil create -quiet -volname Overlook -srcfolder "$stage/image" -format UDZO "$stage/Overlook.dmg"
hdiutil verify -quiet "$stage/Overlook.dmg"
mv -n "$stage/Overlook.dmg" "$dmg"
echo "Local installer (ad hoc, unnotarized) is at $dmg"
