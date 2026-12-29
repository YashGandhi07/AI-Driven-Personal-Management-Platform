#!/bin/bash
# Runs the server tests on a throwaway PostgreSQL in a temporary folder, removed afterwards. Extra arguments go to pytest.
# With --keep-running it starts the API on port 8791 instead, for the app's own tests, until interrupted.
set -euo pipefail
cd "$(dirname "$0")/../server"
dir=$(mktemp -d "${TMPDIR:-/tmp}/avenure-db.XXXXXX"); port=${AVENURE_TEST_PORT:-5544}
trap 'pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1; rm -rf "$dir"' EXIT
initdb -D "$dir/data" -U avenure --auth=trust >/dev/null
pg_ctl -D "$dir/data" -o "-p $port -k $dir -c listen_addresses=127.0.0.1 -c fsync=${AVENURE_FSYNC:-off}" -w start >/dev/null
psql -q -h 127.0.0.1 -p "$port" -U avenure postgres -c "create role avenure_app login nosuperuser nobypassrls" -c "create database avenure_test"
export AVENURE_TEST_OWNER_URL="postgresql+psycopg://avenure@127.0.0.1:$port/avenure_test" AVENURE_TEST_APP_URL="postgresql+psycopg://avenure_app@127.0.0.1:$port/avenure_test"
py=.venv/bin/python; [ -x $py ] || py=python3
if [ "${1:-}" = --keep-running ]; then
  psql -q -h 127.0.0.1 -p "$port" -U avenure avenure_test -c "grant usage on schema public to avenure_app"
  export AVENURE_DATABASE_URL=$AVENURE_TEST_APP_URL AVENURE_MIGRATION_DATABASE_URL=$AVENURE_TEST_OWNER_URL
  export AVENURE_JWT_SECRET=$(openssl rand -hex 32) AVENURE_HMAC_KEY=$(openssl rand -hex 32) AVENURE_DATA_KEY=$(openssl rand -base64 32)
  $py -m alembic upgrade head
  $py -m uvicorn app.main:app --port "${AVENURE_HTTP_PORT:-8791}" 2>&1 | tee "${AVENURE_LOG:-/dev/null}"
else
  $py -m pytest -q "$@"
fi
