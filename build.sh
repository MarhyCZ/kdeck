#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/cache"
mkdir -p .build/cache dist
mode=release
[[ " $* " == *" --debug "* ]] && mode=debug
swift build --disable-sandbox --manifest-cache none -debug-info-format none -c "$mode" --product kdeck
app="$PWD/dist/kdeck.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/$mode/kdeck "$app/Contents/MacOS/kdeck.new"
mv -f "$app/Contents/MacOS/kdeck.new" "$app/Contents/MacOS/kdeck"
sed "s/__BUILD__/$(date +%Y%m%d%H%M)/g" Info.plist.in > "$app/Contents/Info.plist"
if [[ ! -f Resources/AppIcon.icns || -n "$(find Icon -type f -newer Resources/AppIcon.icns)" ]]; then
    if ! tools/make_icon.sh >.build/icon.log 2>&1; then
        echo "Using vector fallback icon (see .build/icon.log)"
        swift tools/fallback.swift
    fi
fi
cp Resources/AppIcon.icns "$app/Contents/Resources/"
if [[ -f Resources/Assets.car ]]; then
    cp Resources/Assets.car "$app/Contents/Resources/"
else
    /usr/libexec/PlistBuddy -c 'Delete :CFBundleIconName' "$app/Contents/Info.plist"
fi
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
if [[ " $* " == *" --open "* ]]; then open "$app"; fi

