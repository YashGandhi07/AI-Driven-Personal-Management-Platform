#!/bin/bash
# Runs once when the database is created: the API's own role is neither owner nor superuser, so row-level security applies.
set -euo pipefail
psql -v ON_ERROR_STOP=1 -v pw="$AVENURE_APP_DB_PASSWORD" -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<'SQL'
create role avenure_app login password :'pw' nosuperuser nobypassrls;
grant usage on schema public to avenure_app;
SQL
