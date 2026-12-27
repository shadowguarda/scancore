#!/usr/bin/env bash
# Puts Java and the host into the built helper:
# assemble.sh <app> <java> <host parts> <out app> <simulator|device>
set -euo pipefail
APP=$1 JAVA=$2 PARTS=$3 OUT=$4 TARGET=$5
rm -rf "$OUT" && cp -R "$APP" "$OUT"
HELPER=$(find "$OUT/Extensions" -maxdepth 1 -name '*.appex')
FRAMEWORK=$HELPER/Frameworks/Java.framework
mkdir -p "$FRAMEWORK"
cp "$JAVA/Java" "$FRAMEWORK/Java"
# Java takes the folder "lib" beside its library as its home.
cp -R "$JAVA/home" "$FRAMEWORK/lib"
PLATFORM=iPhoneSimulator; [ "$TARGET" = device ] && PLATFORM=iPhoneOS
cat > "$FRAMEWORK/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Java</string>
<key>CFBundleIdentifier</key><string>com.mediumdev.scancore.trial.java</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>Java</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM</string></array>
<key>MinimumOSVersion</key><string>26.0</string>
</dict></plist>
PLIST
cp -R "$PARTS/jars" "$HELPER/jars"
cp -R "$PARTS/extension" "$OUT/extension"
codesign --force --sign - "$FRAMEWORK"
codesign --force --sign - "$HELPER"
codesign --force --sign - "$OUT"
