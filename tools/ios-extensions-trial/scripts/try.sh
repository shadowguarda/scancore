#!/usr/bin/env bash
# Runs steps of the trial in the simulator that is on:
# try.sh <app> <out> <steps> [seconds]. The results are in <out>/results.txt;
# fails when the app did not get to its end.
set -uo pipefail
APP=$1 OUT=$2 STEPS=$3 LIMIT=${4:-240}
mkdir -p "$OUT"
ID=$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")
xcrun simctl uninstall booted "$ID" 2> /dev/null
SINCE=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl install booted "$APP" 2>&1 | tee "$OUT/install.txt"
xcrun simctl launch --console-pty booted "$ID" --steps "$STEPS" --port 8123 > "$OUT/console.txt" 2>&1 &
LAUNCH=$!
for _ in $(seq "$LIMIT"); do
  kill -0 $LAUNCH 2> /dev/null || break
  sleep 1
done
kill $LAUNCH 2> /dev/null
sleep 1
grep -a '^RESULT' "$OUT/console.txt" | tr -d '\r' > "$OUT/results.txt"
cat "$OUT/results.txt"
# The helper must not outlive the app.
ps -axo pid,command | grep -a 'TrialHelper.appex/' | grep -v grep > "$OUT/left-running.txt"
echo "helpers still running after the app: $(wc -l < "$OUT/left-running.txt")"
xcrun simctl terminate booted "$ID" 2> /dev/null
DATA=$HOME/Library/Developer/CoreSimulator/Devices
find "$DATA" -path '*tmp/trial/*' -name '*.log' -exec cp {} "$OUT/" \; 2> /dev/null
if grep -q '"ok":true' "$OUT/results.txt"; then exit 0; fi
echo "--- did not finish; the console and what the system said:"
tail -40 "$OUT/console.txt"
xcrun simctl spawn booted log show --style compact --start "$SINCE" --predicate \
  'eventMessage CONTAINS[c] "scancore.trial" OR process == "Trial" OR process == "TrialHelper"' > "$OUT/system.txt" 2>&1
grep -aiE 'error|fail|denied|invalid|extension' "$OUT/system.txt" | cut -c1-400 | tail -40
exit 1
