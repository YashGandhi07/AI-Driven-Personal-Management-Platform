#!/bin/sh
# Screenshots of the running app with made-up sample entries: scripts/shots.sh <folder> <screen>...
# "welcome" shows a new install. Uses the booted iPhone simulator and the last build from scripts/build.sh.
dir=$1; shift; mkdir -p "$dir"
app=${AVENURE_BUILD:-${TMPDIR:-/tmp}/avenure-build}/ios/Build/Products/Debug-iphonesimulator/Avenure.app
xcrun simctl status_bar booted override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
xcrun simctl install booted "$app" || exit 1
for s in "$@"; do
  sample=-sample; [ "$s" = welcome ] && sample=
  xcrun simctl launch --terminate-running-process booted app.avenure.life -uitest $sample -route "$s" $EXTRA >/dev/null
  sleep "${WAIT:-2}"; xcrun simctl io booted screenshot "$dir/$s.png" >/dev/null 2>&1
done
