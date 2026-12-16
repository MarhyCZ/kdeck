#!/bin/zsh
# Headless SDK build. The Xcode target handles icons and provisioning for distribution.
set -euo pipefail
cd "${0:A:h:h}"
sdk=${1:-iphonesimulator}
target=arm64-apple-ios18.0
if [[ $sdk == iphonesimulator ]]; then target+=-simulator
elif [[ $sdk != iphoneos ]]; then exit 2
fi
root="$PWD/.build/phone-$sdk"
app="$root/kdeck.app"
mkdir -p "$app" "$PWD/.build/cache"
export SDKROOT=$(xcrun --sdk "$sdk" --show-sdk-path)
flags=(-disable-sandbox -swift-version 6 -parse-as-library -target "$target" -sdk "$SDKROOT" -module-cache-path "$PWD/.build/cache")
swiftc "${flags[@]}" -module-name KdeckKit -emit-module -emit-module-path "$root/KdeckKit.swiftmodule" \
    -emit-library -static -o "$root/libKdeckKit.a" Sources/KdeckKit/*.swift
swiftc "${flags[@]}" -default-isolation MainActor -module-name KdeckPhone -I "$root" -L "$root" -lKdeckKit \
    Sources/Kdeck/{Connections,Workspace,Demo,LogModel,GoogleConnect,ActionSheet,MetricHistoryView,NodesView,StatefulRollouts}.swift iOS/App/*.swift -o "$app/kdeck"
cp iOS/Info.plist "$app/Info.plist"
plutil -replace CFBundleIdentifier -string com.michal.kdeck "$app/Info.plist"
plutil -replace CFBundleExecutable -string kdeck "$app/Info.plist"
plutil -replace MinimumOSVersion -string 18.0 "$app/Info.plist"
plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$app/Info.plist"
if [[ $sdk == iphonesimulator ]]; then
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
else
    plutil -replace CFBundleSupportedPlatforms -json '["iPhoneOS"]' "$app/Info.plist"
fi
echo "Built $app"
