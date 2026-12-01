#!/bin/sh
# BSD-grep compatible guards for the local and AWS Terraform roots.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
LOCAL_DIR="$ROOT/terraform/environments/local"
AWS_DIR="$ROOT/terraform/environments/aws"

search() {
    find "$1" -type f \( -name '*.tf' -o -name '*.tfvars' \) -exec grep -E "$2" {} + >/dev/null 2>&1
}

if search "$LOCAL_DIR" 'amazonaws\.com|aws_internet_gateway|aws_nat_gateway|aws_eip|aws_vpc_endpoint'; then
    echo "Refusing to continue: the local environment references a real AWS network resource or endpoint." >&2
    exit 1
fi

if search "$AWS_DIR" '127\.0\.0\.1:4566|localhost:4566'; then
    echo "Refusing to continue: the AWS environment references LocalStack." >&2
    exit 1
fi

if search "$ROOT/terraform" 'cidr_blocks[[:space:]]*=[[:space:]]*\[[^]]*0\.0\.0\.0/0'; then
    echo "Refusing to continue: a Terraform resource allows 0.0.0.0/0." >&2
    exit 1
fi

if find "$ROOT" \
    \( -path "$ROOT/.git" -o -path '*/.terraform' -o -path '*/state-backups' -o -name '*.tfstate' -o -name '*.tfstate.*' \) -prune -o \
    -type f -exec grep -E 'AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY' {} + >/dev/null 2>&1; then
    echo "Refusing to continue: a possible credential or private key was found." >&2
    exit 1
fi

if find "$ROOT/config" -name '*.json' -exec grep -E '"password"[[:space:]]*:' {} + >/dev/null 2>&1; then
    echo "Refusing to continue: a password field was found in config JSON." >&2
    exit 1
fi

endpoint=""
if [ -f "$LOCAL_DIR/terraform.tfvars" ]; then
    endpoint=$(sed -n 's/^[[:space:]]*localstack_endpoint[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' \
        "$LOCAL_DIR/terraform.tfvars")
fi
if [ -z "$endpoint" ]; then
    endpoint=$(sed -n 's/^[[:space:]]*default[[:space:]]*=[[:space:]]*"\(http:\/\/[^"]*:4566\)".*/\1/p' \
        "$LOCAL_DIR/variables.tf" | head -n 1)
fi

case "$endpoint" in
    http://127.0.0.1:4566|http://localhost:4566) ;;
    *)
        echo "Refusing to continue: local endpoint '$endpoint' is not LocalStack on port 4566." >&2
        exit 1
        ;;
esac

export AWS_ACCESS_KEY_ID=test
export AWS_SECRET_ACCESS_KEY=test
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
export AWS_EC2_METADATA_DISABLED=true
export AWS_PAGER=""
if [ -n "${AWS_PROFILE+x}" ]; then
    unset AWS_PROFILE
fi
if [ -n "${AWS_DEFAULT_PROFILE+x}" ]; then
    unset AWS_DEFAULT_PROFILE
fi
if [ -n "${AWS_SESSION_TOKEN+x}" ]; then
    unset AWS_SESSION_TOKEN
fi
export TF_IN_AUTOMATION=1
export TF_VAR_localstack_endpoint="$endpoint"
