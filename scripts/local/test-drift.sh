#!/bin/sh
# Change one Terraform-managed network tag through the LocalStack API, then reconcile it.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)

if [ "${CONFIRM:-}" != "local-test" ]; then
    echo "Refusing to run the drift test. Re-run with CONFIRM=local-test." >&2
    exit 1
fi

# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

export AWS_ENDPOINT_URL="${TF_VAR_localstack_endpoint}"
AWS="aws --endpoint-url ${TF_VAR_localstack_endpoint} --region ${AWS_DEFAULT_REGION}"
vpc_id=$($AWS ec2 describe-vpcs \
    --filters Name=tag:Project,Values=active-directory-lab Name=tag:Name,Values=adlab-local-vpc \
    --query 'Vpcs[0].VpcId' --output text)
if [ -z "$vpc_id" ] || [ "$vpc_id" = "None" ]; then
    echo "The lab VPC is not present. Apply the local environment before testing drift." >&2
    exit 1
fi

restore() {
    $AWS ec2 create-tags --resources "$vpc_id" --tags Key=Name,Value=adlab-local-vpc >/dev/null
}
trap restore EXIT

sh "$ROOT/scripts/local/plan-clean.sh"
$AWS ec2 create-tags --resources "$vpc_id" --tags Key=Name,Value=adlab-local-vpc-drift >/dev/null
current=$($AWS ec2 describe-vpcs --vpc-ids "$vpc_id" --query 'Vpcs[0].Tags[?Key==`Name`].Value' --output text)
if [ "$current" != "adlab-local-vpc-drift" ]; then
    echo "LocalStack did not accept the drift tag. Current Name is '$current'." >&2
    exit 1
fi

set +e
sh "$ROOT/scripts/local/plan-clean.sh"
plan_code=$?
set -e
if [ "$plan_code" -ne 2 ]; then
    echo "Expected the plan to detect the VPC tag drift, exit code was ${plan_code}." >&2
    exit 1
fi

sh "$ROOT/scripts/local/terraform.sh" apply
restored=$($AWS ec2 describe-vpcs --vpc-ids "$vpc_id" --query 'Vpcs[0].Tags[?Key==`Name`].Value' --output text)
if [ "$restored" != "adlab-local-vpc" ]; then
    echo "Apply left the VPC Name tag as '$restored'." >&2
    exit 1
fi
sh "$ROOT/scripts/local/plan-clean.sh"
echo "Drift test passed."
