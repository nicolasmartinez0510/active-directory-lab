#!/bin/sh
# Static guards for the LocalStack DHCP tag workaround and the local scripts.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
fail=0

bad() {
    printf 'FAIL %s\n' "$1" >&2
    fail=1
}

ok() {
    printf 'OK   %s\n' "$1"
}

network="$ROOT/terraform/modules/network/main.tf"
local_main="$ROOT/terraform/environments/local/main.tf"
aws_main="$ROOT/terraform/environments/aws/main.tf"
tagger="$ROOT/scripts/local/ensure-dhcp-tags.sh"
releaser="$ROOT/scripts/local/release-stale-addresses.sh"

if grep -q 'tags[[:space:]]*=[[:space:]]*local.dhcp_tags' "$network" && ! grep -q 'ignore_changes' "$network"; then
    ok "network module keeps declared DHCP tags"
else
    bad "network module must declare DHCP tags and must not ignore changes"
fi

if grep -q 'ensure-dhcp-tags.sh' "$local_main" && grep -q 'localstack_dhcp_tags' "$local_main"; then
    ok "local environment reapplies DHCP tags after create"
else
    bad "local environment is missing the DHCP tag supplement"
fi

if grep -q 'ensure-dhcp-tags.sh' "$aws_main" || grep -q 'localstack_dhcp_tags' "$aws_main"; then
    bad "AWS environment references the LocalStack DHCP workaround"
else
    ok "AWS environment does not use the LocalStack DHCP workaround"
fi

if grep -q 'assert-local-boundary.sh' "$tagger" && grep -q 'create-tags' "$tagger"; then
    ok "DHCP tagger uses the local boundary and create-tags"
else
    bad "DHCP tagger must use the local boundary and call create-tags"
fi

if grep -q '|| true' "$releaser"; then
    bad "stale address release hides failures"
else
    ok "stale address release reports failures"
fi

if find "$ROOT/terraform" -name '*.tf' -exec grep -E 'ignore_changes[[:space:]]*=[[:space:]]*all' {} + >/dev/null 2>&1; then
    bad "a Terraform resource ignores every change"
else
    ok "no resource ignores every change"
fi

exit "$fail"
