#!/bin/sh
# Makes a signed Workbench DMG with the drag-to-Applications window.
# Usage: Packaging/make-dmg.sh <path to Workbench.app> <output .dmg>
set -eu

app=$1
dmg=$2
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

swift "$here/dmg-background.swift" "$work/background.png" 1
swift "$here/dmg-background.swift" "$work/background@2x.png" 2
tiffutil -cathidpicheck "$work/background.png" "$work/background@2x.png" -out "$work/background.tiff"

rm -f "$dmg"
uvx dmgbuild -s "$here/dmg-settings.py" -D app="$app" -D background="$work/background.tiff" Workbench "$dmg"
codesign --sign "Developer ID Application: Tungsten Design AB (C56P94M635)" --timestamp "$dmg"
