#!/bin/sh
# Builds the app for the iPhone simulator and the Mac at the same time. Usage: scripts/build.sh [Debug|Release]
cd "$(dirname "$0")/.." || exit 1
out=${AVENURE_BUILD:-${TMPDIR:-/tmp}/avenure-build}; mkdir -p "$out"
one() { xcodebuild -project Avenure.xcodeproj -scheme Avenure -configuration "$1" -destination "$2" -derivedDataPath "$out/$3" build >"$out/$3.log" 2>&1; s=$?
  grep -E "^/.*(error|warning):" "$out/$3.log" | sed "s|$PWD/||" | sort -u; echo "$3: $([ $s = 0 ] && echo built || echo FAILED)"; return $s; }
one "${1:-Debug}" "generic/platform=iOS Simulator" ios & a=$!
one "${1:-Debug}" "platform=macOS" mac & b=$!
wait $a; x=$?; wait $b; y=$?; exit $((x + y))
