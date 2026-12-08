#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."
mode=${1:-run}
case "$mode" in run|--build|--verify) ;; *) echo 'Usage: build_and_run.sh [--build|--verify]' >&2; exit 2;; esac
# Use the same development identity for the executable and its native library.
# Hardened Runtime validates that identity again when the engine is loaded.
signer=${FOLIO_SIGNING_IDENTITY:-"Apple Development"}
(cd Vendor/PDFium && shasum -a 256 -c SHA256SUMS)
swift build -c release --product Folio
product_dir=$(swift build -c release --show-bin-path)
bundle="$PWD/dist/Folio.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 644 Bundle/Folio.icns "$bundle/Contents/Resources/Folio.icns"
install -m 644 LICENSE THIRD_PARTY_NOTICES.md "$bundle/Contents/Resources/"
mkdir -p "$bundle/Contents/Frameworks" "$bundle/Contents/Resources/PDFium-Licenses"
install -m 755 Vendor/PDFium/lib/libpdfium.dylib "$bundle/Contents/Frameworks/libpdfium.dylib"
cp -R Vendor/PDFium/licenses/. "$bundle/Contents/Resources/PDFium-Licenses/"
codesign --force --sign "$signer" --timestamp=none --options runtime "$bundle/Contents/Frameworks/libpdfium.dylib"
install -m 755 "$product_dir/Folio" "$bundle/Contents/MacOS/Folio"
install -m 644 Bundle/Info.plist "$bundle/Contents/Info.plist"
codesign --force --sign "$signer" --timestamp=none --options runtime --entitlements Bundle/Folio.entitlements "$bundle"
codesign --verify --deep --strict "$bundle"
"$bundle/Contents/MacOS/Folio" --check-engine
if [[ "$mode" == --build ]]; then exit 0; fi
binary="$bundle/Contents/MacOS/Folio"
# A previously opened window must not mask a failure to launch this build.
running_pids() {
    ps -A -o pid=,comm= | awk -v path="$binary" '{pid=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == path) print pid}'
}
previous=$(running_pids)
/usr/bin/open -n "$bundle"
if [[ "$mode" == --verify ]]; then
    for attempt in {1..20}; do
        for pid in $(running_pids); do
            if ! grep -Fxq "$pid" <<< "$previous"; then
                sleep 1
                if running_pids | grep -Fxq "$pid"; then exit 0; fi
            fi
        done
        sleep 0.25
    done
    echo 'A new Folio process did not stay running.' >&2
    exit 1
fi
