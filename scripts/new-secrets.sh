#!/bin/bash
# Prints fresh secrets for server/.env. Nothing is stored or sent anywhere.
# Keep AVENURE_DATA_KEY safe and apart from the database backups: without it, synced data can't be read.
set -euo pipefail
for name in OWNER_DB_PASSWORD APP_DB_PASSWORD JWT_SECRET HMAC_KEY; do echo "AVENURE_$name=$(openssl rand -hex 32)"; done
echo "AVENURE_DATA_KEY=$(openssl rand -base64 32)"
