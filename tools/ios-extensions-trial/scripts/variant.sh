#!/usr/bin/env bash
# The app as a sideloading tool would leave it: variant.sh <app> <out> <kind>
#   ids      new bundle ids for the app and the helper, nothing else
#   points   the same, and the extension point renamed on both sides
#   plugins  as points, with the helper in PlugIns, the folder those tools know
set -euo pipefail
APP=$1 OUT=$2 KIND=$3
OLD=com.mediumdev.scancore.trial NEW=com.mediumdev.scancore.trial.ABCDE12345
rm -rf "$OUT" && cp -R "$APP" "$OUT"
HELPER=$(find "$OUT/Extensions" -maxdepth 1 -name '*.appex')
plutil -replace CFBundleIdentifier -string "$NEW" "$OUT/Info.plist"
plutil -replace CFBundleIdentifier -string "$NEW.helper" "$HELPER/Info.plist"
if [ "$KIND" != ids ]; then
  find "$OUT" \( -name '*.appexpt' -o -name '*.appext' -o -path '*.appex/Info.plist' \) | while read -r FILE; do
    plutil -convert xml1 "$FILE"
    sed -i '' -e "s/$OLD\.ABCDE12345/$OLD/g" -e "s/$OLD/$NEW/g" "$FILE"
    plutil -p "$FILE"
  done
fi
if [ "$KIND" = plugins ]; then
  mkdir -p "$OUT/PlugIns"
  mv "$HELPER" "$OUT/PlugIns/"
  HELPER=$OUT/PlugIns/$(basename "$HELPER")
fi
codesign --force --sign - "$HELPER"
codesign --force --sign - "$OUT"
