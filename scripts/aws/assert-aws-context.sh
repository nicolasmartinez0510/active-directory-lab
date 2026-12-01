#!/bin/sh
# Confirm an explicit AWS account before any real AWS command.
# Usage: assert-aws-context.sh <operation>
set -eu

OPERATION=${1:-aws}
PROFILE=${AWS_PROFILE:-}
REGION=${AWS_REGION:-}
EXPECTED=${EXPECTED_ACCOUNT_ID:-}

if [ -z "$PROFILE" ] || [ -z "$REGION" ] || [ -z "$EXPECTED" ]; then
    echo "Set AWS_PROFILE, AWS_REGION, and EXPECTED_ACCOUNT_ID before '$OPERATION'." >&2
    exit 1
fi

case "$EXPECTED" in
    000000000000)
        echo "Refusing account 000000000000. That identifier belongs to LocalStack." >&2
        exit 1
        ;;
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
    *)
        echo "EXPECTED_ACCOUNT_ID must be a 12-digit account id." >&2
        exit 1
        ;;
esac

case "$REGION" in
    [a-z][a-z]-[a-z]*-[0-9]) ;;
    *)
        echo "AWS_REGION '$REGION' does not look like a region." >&2
        exit 1
        ;;
esac

unset AWS_ENDPOINT_URL || true
unset AWS_ACCESS_KEY_ID || true
unset AWS_SECRET_ACCESS_KEY || true
unset AWS_SESSION_TOKEN || true

ACTUAL=$(aws sts get-caller-identity --profile "$PROFILE" --region "$REGION" --query Account --output text)
if [ "$ACTUAL" != "$EXPECTED" ]; then
    echo "Refusing '$OPERATION': profile '$PROFILE' is account $ACTUAL, expected $EXPECTED." >&2
    exit 1
fi

echo "AWS context confirmed for account $ACTUAL in $REGION using profile $PROFILE."
