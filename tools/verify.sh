#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/cache"
./build.sh "$@"
swift test --disable-sandbox --manifest-cache none
tools/ios-build.sh iphonesimulator
echo 'PASS iPhone app and shared library for iOS Simulator'
export KDECK_TEST_CERT_DIR=$(mktemp -d)
trap 'rm -rf "$KDECK_TEST_CERT_DIR"' EXIT
for key in rsa ec; do
    args=(-newkey rsa:2048)
    if [[ "$key" == ec ]]; then args=(-newkey ec -pkeyopt ec_paramgen_curve:prime256v1); fi
    openssl req -x509 -nodes -days 1 -subj '/CN=example.invalid' "${args[@]}" \
        -keyout "$KDECK_TEST_CERT_DIR/$key.key" -out "$KDECK_TEST_CERT_DIR/$key.pem" 2>/dev/null
done
dist/kdeck.app/Contents/MacOS/kdeck --selftest
