#!/usr/bin/env bash
# Stop the local stack. --wipe also deletes the DB and the saves (volumes).
set -euo pipefail
cd "$(dirname "$0")"
if [ "${1:-}" = "--wipe" ]; then docker compose down -v; else docker compose down; fi
