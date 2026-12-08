#!/bin/bash
set -euo pipefail

case "${1:-}:$#" in
    canvas:1)
        target=Folio
        modules=(CFolioPDF FolioObjects FolioCore FolioIO)
        ;;
    objects:2)
        target=FolioObjects
        modules=(CFolioPDF FolioObjects)
        report=$2
        [[ "$report" == /* ]] || report="$PWD/$report"
        if [[ -e "$report" || -L "$report" ]]; then
            echo "Choose a new path for the audit report: $report" >&2
            exit 2
        fi
        ;;
    *)
        echo "Usage: $0 canvas | objects OUTPUT_JSON" >&2
        exit 2
        ;;
esac

cd -P "$(dirname "$0")/.."
swift build --target "$target"
products=$(swift build --show-bin-path)
includes=(-I Vendor/PDFium/Bridge/include)
objects=()
if [[ -f "$products/CFolioPDF.o" ]]; then
    # Swift Build emits a linked object for each package target.
    includes+=(-I "$products")
    for module in "${modules[@]}"; do objects+=("$products/$module.o"); done
else
    # The native SwiftPM backend emits an object per source file.
    includes+=(-I "$products/Modules")
    for module in "${modules[@]}"; do objects+=("$products/$module.build/"*.o); done
fi

scratch=$(mktemp -d)
trap 'rm -f "$scratch/runner"; rmdir "$scratch"' EXIT
compiler=(swiftc -swift-version 6 -target arm64-apple-macosx15.0)
if [[ $target == Folio ]]; then
    # Compile the actual views with the offscreen check as their entry point.
    sources=()
    for source in Sources/Folio/*.swift; do
        if [[ "$source" != Sources/Folio/FolioApp.swift ]]; then sources+=("$source"); fi
    done
    "${compiler[@]}" -parse-as-library "${includes[@]}" "${objects[@]}" \
        "${sources[@]}" Trial/check-canvas.swift -o "$scratch/runner"
    "$scratch/runner" -AppleShowScrollBars Always
else
    "${compiler[@]}" -O "${includes[@]}" "${objects[@]}" Trial/check-object-edits.swift -o "$scratch/runner"
    "$scratch/runner" Trial/Fixtures "$report"
fi
