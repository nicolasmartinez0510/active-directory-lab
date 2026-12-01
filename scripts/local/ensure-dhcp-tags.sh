#!/bin/sh
# LocalStack Community 4.14 accepts TagSpecifications on CreateDhcpOptions and
# discards them. CreateTags persists the declared map. This script only talks
# to the loopback endpoint selected by the local boundary.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

if [ -z "${DHCP_OPTIONS_ID:-}" ] || [ -z "${DHCP_TAGS_JSON:-}" ]; then
    echo "DHCP_OPTIONS_ID and DHCP_TAGS_JSON are required." >&2
    exit 1
fi

case "$DHCP_OPTIONS_ID" in
    dopt-*) ;;
    *)
        echo "Refusing to tag unexpected DHCP options id '$DHCP_OPTIONS_ID'." >&2
        exit 1
        ;;
esac

export AWS_ENDPOINT_URL="${TF_VAR_localstack_endpoint}"

python3 - "$TF_VAR_localstack_endpoint" "$AWS_DEFAULT_REGION" "$DHCP_OPTIONS_ID" "$DHCP_TAGS_JSON" <<'PY'
import json
import subprocess
import sys
import time

endpoint, region, dhcp_id, raw = sys.argv[1:5]
tags = json.loads(raw)
if not isinstance(tags, dict) or not tags:
    sys.exit("DHCP tag map is empty.")
for key, value in tags.items():
    if not isinstance(key, str) or not isinstance(value, str) or not key or not value:
        sys.exit("Invalid DHCP tag %r=%r." % (key, value))
    if any(character in key or character in value for character in ",\n\r"):
        sys.exit("DHCP tag %s contains a character the AWS CLI tag syntax cannot carry." % key)

base = ["aws", "--endpoint-url", endpoint, "--region", region, "--output", "json"]
create = base + ["ec2", "create-tags", "--resources", dhcp_id, "--tags"]
for key in sorted(tags):
    create.append("Key=%s,Value=%s" % (key, tags[key]))
subprocess.check_call(create)

deadline = time.time() + 20
missing = tags
while True:
    described = subprocess.check_output(
        base + ["ec2", "describe-dhcp-options", "--dhcp-options-ids", dhcp_id]
    )
    body = json.loads(described)
    options = body.get("DhcpOptions") or []
    if not options:
        found = {}
    else:
        found = {item["Key"]: item["Value"] for item in options[0].get("Tags") or []}
    missing = {key: value for key, value in tags.items() if found.get(key) != value}
    if not missing:
        sys.stdout.write("DHCP options %s has the declared tags.\n" % dhcp_id)
        break
    if time.time() >= deadline:
        sys.exit("LocalStack did not persist DHCP tags: %s." % ", ".join(sorted(missing)))
    time.sleep(1)
PY
