#!/usr/bin/env bash
# The host for the helper: jars.sh <built host's lib folder> <built test
# extension's folder> <out>. The host is the one computers run, unchanged;
# left out are the jars that only work there or carry code of their own for
# each system.
set -euo pipefail
cd "$(dirname "$0")/.."
LIB=$1 EXTENSION=$2 OUT=$3
rm -rf "$OUT" && mkdir -p "$OUT/jars" "$OUT/extension" "$OUT/work"
cp "$LIB"/*.jar "$OUT/jars/"
cp "$EXTENSION"/{testext.apk,testext.jar,signer.txt} "$OUT/extension/"
(
  cd "$OUT/jars"
  # Browser; SQLite; JavaScript engine; pictures beyond what Java reads.
  rm -f jcef-*.jar sqlite-jdbc-*.jar quickjs-jvm*.jar zstd-kmp*.jar webp-imageio-*.jar imageio-*.jar common-{image,io,lang}-*.jar
)
# The one class that has to change: the clock asks java.management, a module
# the small Java does not have.
CLOCK=../../host/compat/src/main/java/android/os/SystemClock.java
mkdir -p "$OUT/work/android/os" "$OUT/work/classes"
sed -e '/^import java.lang.management/d' -e 's|ManagementFactory.getRuntimeMXBean().getUptime()|System.nanoTime() / 1_000_000L|' "$CLOCK" > "$OUT/work/android/os/SystemClock.java"
if grep -q ManagementFactory "$OUT/work/android/os/SystemClock.java"; then echo "The clock has changed, look at jars.sh" >&2; exit 1; fi
SEPARATOR=:; case "$(uname)" in MINGW* | MSYS*) SEPARATOR=';' ;; esac
CLASSPATH=$(printf "%s$SEPARATOR" "$OUT"/jars/*.jar)
javac -nowarn -proc:none --release 17 -encoding UTF-8 -cp "$CLASSPATH" -d "$OUT/work/classes" "$OUT/work/android/os/SystemClock.java" java/trial/Hello.java
jar --create --file "$OUT/jars/trial.jar" -C "$OUT/work/classes" .
rm -rf "$OUT/work"
du -sh "$OUT/jars" "$OUT/extension"
