#!/bin/bash
# Builds "Maschine to Ableton.app" into ~/Applications (or $1).
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-/Applications}/Maschine to Ableton.app"
mkdir -p "$(dirname "$OUT")"
rm -rf "$OUT"
osacompile -o "$OUT" "$HERE/Maschine to Ableton.applescript"
cp "$HERE/fetch_exports.sh" "$HERE/live_to_maschine.py" "$HERE/merge_into_live_set.py" "$HERE/name_minifreak_presets.py" "$HERE/../device/Scripts/Shared/AbletonExport/relink_samples.py" "$OUT/Contents/Resources/"
chmod +x "$OUT/Contents/Resources/fetch_exports.sh"
echo "built $OUT"
