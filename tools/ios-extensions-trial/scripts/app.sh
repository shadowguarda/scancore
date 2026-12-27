#!/usr/bin/env bash
# Builds the trial app with its helper, without Java:
# app.sh <iphonesimulator|iphoneos> <out>. Needs xcodegen and a JDK (jni.h).
set -euo pipefail
cd "$(dirname "$0")/.."
SDK=$1 OUT=$2
mkdir -p "$OUT" && OUT=$(cd "$OUT" && pwd)
xcodegen generate --quiet --spec project.yml
SIGNING=()
[ "$SDK" = iphoneos ] && SIGNING=(CODE_SIGNING_ALLOWED=NO)
xcodebuild -project Trial.xcodeproj -target Trial -configuration Release -sdk "$SDK" ARCHS=arm64 \
  JNI_HEADERS="$JAVA_HOME/include" SYMROOT="$OUT/build" OBJROOT="$OUT/objects" ${SIGNING[@]+"${SIGNING[@]}"} build > "$OUT/xcodebuild.log" 2>&1 || {
  grep -E 'error:|warning: .*xtension' "$OUT/xcodebuild.log" | sort -u | head -40
  tail -30 "$OUT/xcodebuild.log"
  exit 1
}
rm -rf "$OUT/Trial.app"
cp -R "$OUT/build/Release-$SDK/Trial.app" "$OUT/Trial.app"
find "$OUT/Trial.app" | sed "s|$OUT/||"
# What the build wrote about the extension point, on both sides.
find "$OUT/Trial.app" \( -name '*.appexpt' -o -name '*.appext' -o -path '*Extensions/*Info.plist' \) -print -exec plutil -p {} \;
