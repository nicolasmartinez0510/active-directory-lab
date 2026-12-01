#!/bin/sh
# Exit 0 when the local plan is empty, 2 when it proposes changes, 1 on error.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
output=$(mktemp)
trap 'rm -f "$output"' EXIT

set +e
sh "$ROOT/scripts/local/terraform.sh" plan -detailed-exitcode -no-color >"$output" 2>&1
code=$?
set -e
cat "$output"

if [ "$code" -eq 0 ]; then
    echo "Plan is empty."
    exit 0
fi
if [ "$code" -eq 2 ]; then
    echo "Plan reported changes." >&2
    exit 2
fi
echo "Plan failed with exit code ${code}." >&2
exit 1
