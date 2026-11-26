#!/usr/bin/env bash
set -euo pipefail

URL="${1:-http://localhost:8000/health}"

echo "Checking $URL"

curl --fail --silent --show-error "$URL"

echo
echo "Application health check passed."
