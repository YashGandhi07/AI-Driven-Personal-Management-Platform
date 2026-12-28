#!/bin/bash
# Runs the app's sync and account client against the real server and a throwaway PostgreSQL.
set -euo pipefail
cd "$(dirname "$0")/.."
export AVENURE_LOG=$(mktemp) AVENURE_LIVE=http://127.0.0.1:8791 AVENURE_TEST_PORT=5546
scripts/test-server.sh --keep-running >/dev/null 2>&1 & server=$!
trap 'pkill -TERM -P $server -f uvicorn; wait $server 2>/dev/null; rm -f "$AVENURE_LOG"' EXIT
for _ in $(seq 60); do curl -fs $AVENURE_LIVE/healthz >/dev/null && break; sleep 0.5; done
cd AvenureKit && swift test --filter LiveServerTests
