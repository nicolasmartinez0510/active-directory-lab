#!/bin/sh
# Start or stop only instances tagged as this lab in the confirmed account.
# Usage: set-instance-state.sh start|stop
set -eu

ACTION=${1:-}
ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/aws/assert-aws-context.sh" "aws-$ACTION"

case "$ACTION" in
    start)
        [ "${CONFIRM:-}" = "aws-start" ] || {
            echo "Refusing to start instances. Re-run with CONFIRM=aws-start." >&2
            exit 1
        }
        FROM_STATE="stopped"
        AWS_OPERATION="start-instances"
        ;;
    stop)
        [ "${CONFIRM:-}" = "aws-stop" ] || {
            echo "Refusing to stop instances. Re-run with CONFIRM=aws-stop." >&2
            exit 1
        }
        FROM_STATE="running"
        AWS_OPERATION="stop-instances"
        ;;
    *)
        echo "Usage: set-instance-state.sh start|stop" >&2
        exit 1
        ;;
esac

IDS=$(aws ec2 describe-instances \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" \
    --filters \
        "Name=tag:Project,Values=active-directory-lab" \
        "Name=tag:ManagedBy,Values=terraform" \
        "Name=tag:Environment,Values=aws" \
        "Name=tag:LabComponent,Values=compute" \
        "Name=instance-state-name,Values=$FROM_STATE" \
    --query 'Reservations[].Instances[].[InstanceId,Tags[?Key==`ComputerName`].Value | [0]]' \
    --output text)

if [ -z "$IDS" ]; then
    echo "No $FROM_STATE lab instances matched the required tags in $AWS_REGION." >&2
    exit 1
fi

status=0
while read -r instance_id computer_name; do
    [ -n "${instance_id:-}" ] || continue
    case "$computer_name" in
        DC01|CLIENT01|DC02) ;;
        *)
            echo "Refusing to operate on $instance_id with ComputerName '$computer_name'." >&2
            status=1
            ;;
    esac
done <<EOF
$IDS
EOF
if [ "$status" -ne 0 ]; then
    exit 1
fi

INSTANCE_IDS=$(printf '%s\n' "$IDS" | awk '{print $1}' | tr '\n' ' ')
# shellcheck disable=SC2086
aws ec2 "$AWS_OPERATION" \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" \
    --instance-ids $INSTANCE_IDS \
    --output table

echo "Requested $ACTION for lab instances:$INSTANCE_IDS"
