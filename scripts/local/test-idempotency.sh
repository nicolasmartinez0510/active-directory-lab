#!/bin/sh
# Apply twice and require an empty plan after each apply.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)

if [ "${CONFIRM:-}" != "local-test" ]; then
    echo "Refusing to run the idempotency test. Re-run with CONFIRM=local-test." >&2
    exit 1
fi

docker compose -f "$ROOT/docker-compose.yml" up -d --wait --wait-timeout 180
sh "$ROOT/scripts/local/terraform.sh" apply
sh "$ROOT/scripts/local/plan-clean.sh"
sh "$ROOT/scripts/local/terraform.sh" apply
sh "$ROOT/scripts/local/plan-clean.sh"
echo "Idempotency test passed."
