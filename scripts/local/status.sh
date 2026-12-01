#!/bin/sh
# Show the simulator, its health summary, and whether a local state exists.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

docker compose -f "$ROOT/docker-compose.yml" ps
health=$(curl -fsS "${TF_VAR_localstack_endpoint}/_localstack/health")
printf '%s\n' "$health" | python3 -c '
import json, sys
body = json.load(sys.stdin)
services = body.get("services", {})
wanted = ("ec2", "iam", "sts")
print("edition=%s version=%s" % (body.get("edition", "?"), body.get("version", "?")))
for name in wanted:
    print("service %s=%s" % (name, services.get(name, "missing")))
'

state="$ROOT/terraform/environments/local/terraform.tfstate"
if [ ! -f "$state" ]; then
    echo "Terraform state: absent"
    exit 0
fi
echo "Terraform state: $state"
sh "$ROOT/scripts/local/terraform.sh" output
