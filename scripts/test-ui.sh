#!/bin/bash
# Runs the UI tests on the booted iPhone simulator, with the real server and a throwaway database behind them.
# Extra arguments go to xcodebuild, for example -only-testing:AvenureUITests/LocalJourney
set -euo pipefail
cd "$(dirname "$0")/.."
export AVENURE_LOG=$(mktemp) AVENURE_TEST_PORT=5548 AVENURE_HTTP_PORT=8792 out=${AVENURE_BUILD:-${TMPDIR:-/tmp}/avenure-build}
scripts/test-server.sh --keep-running >/dev/null 2>&1 & server=$!
trap 'pkill -TERM -P $server -f uvicorn; wait $server 2>/dev/null || true; rm -f "$AVENURE_LOG"' EXIT
for _ in $(seq 60); do curl -fs http://127.0.0.1:$AVENURE_HTTP_PORT/healthz >/dev/null && break; sleep 0.5; done
export TEST_RUNNER_AVENURE_LIVE=http://127.0.0.1:$AVENURE_HTTP_PORT TEST_RUNNER_AVENURE_LOG=$AVENURE_LOG
rm -rf "$out/ui.xcresult"
id=$(xcrun simctl list devices booted | grep -oE '[0-9A-F-]{36}' | head -1)
xcodebuild test -project Avenure.xcodeproj -scheme Avenure -destination "id=$id" -derivedDataPath "$out/ios" -parallel-testing-enabled ${AVENURE_PARALLEL:-YES} -parallel-testing-worker-count 2 -resultBundlePath "$out/ui.xcresult" "$@" >"$out/ui.log" 2>&1 || s=$?
grep -E "Test Case.*(passed|failed)|: error:|\*\* TEST" "$out/ui.log" | sed "s|$PWD/||" | sort -u
exit ${s:-0}
