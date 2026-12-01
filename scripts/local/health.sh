#!/bin/sh
# Check simulator health and compare the simulated lab with the declared design.
# Exit 2 when Terraform still proposes changes.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

health=$(curl -fsS "${TF_VAR_localstack_endpoint}/_localstack/health")
python3 -c '
import json, sys
body = json.loads(sys.argv[1])
services = body.get("services", {})
problems = []
if body.get("edition") != "community":
    problems.append("edition is %s" % body.get("edition"))
if body.get("version") != "4.14.0":
    problems.append("version is %s" % body.get("version"))
for name in ("ec2", "iam", "sts"):
    if services.get(name) not in ("running", "available"):
        problems.append("%s is %s" % (name, services.get(name, "missing")))
if problems:
    sys.exit("LocalStack health mismatch: " + "; ".join(problems))
print("LocalStack 4.14.0 community is healthy.")
' "$health"

sh "$ROOT/scripts/local/assert-deployed-lab.sh"
sh "$ROOT/scripts/local/plan-clean.sh"
