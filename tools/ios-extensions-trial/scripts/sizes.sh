#!/usr/bin/env bash
# What each part adds to the package, zipped as an IPA is:
# sizes.sh <app without Java> <assembled app>
set -euo pipefail
zipped() { local FILE; FILE=$(mktemp -u).zip; (cd "$(dirname "$1")" && zip -qr9 "$FILE" "$(basename "$1")"); wc -c < "$FILE"; rm -f "$FILE"; }
line() { printf 'SIZE %-28s %7.1f MB on disk %7.1f MB zipped\n' "$1" "$(echo "$(du -sk "$2" | cut -f1) / 1024" | bc -l)" "$(echo "$(zipped "$2") / 1048576" | bc -l)"; }
HELPER=$(find "$2/Extensions" -maxdepth 1 -name '*.appex')
line "app and helper without Java" "$1"
line "Java library" "$HELPER/Frameworks/Java.framework/Java"
line "Java home (modules)" "$HELPER/Frameworks/Java.framework/lib"
line "host jars" "$HELPER/jars"
line "everything" "$2"
