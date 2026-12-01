#!/bin/sh
# LocalStack refuses to detach a primary interface. DeleteNetworkInterface still
# removes it after the instance has been terminated. DC02's reservation is kept.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

export AWS_ENDPOINT_URL="${TF_VAR_localstack_endpoint}"
AWS="aws --endpoint-url ${TF_VAR_localstack_endpoint} --region ${AWS_DEFAULT_REGION}"

ids=$($AWS ec2 describe-network-interfaces \
    --filters Name=addresses.private-ip-address,Values=10.100.1.10,10.100.1.20 \
    --query 'NetworkInterfaces[].NetworkInterfaceId' --output text)
if [ -z "$ids" ] || [ "$ids" = "None" ]; then
    echo "No primary lab interfaces to delete."
    exit 0
fi

for eni_id in $ids; do
    attachment_id=$($AWS ec2 describe-network-interfaces --network-interface-ids "$eni_id" \
        --query 'NetworkInterfaces[0].Attachment.AttachmentId' --output text)
    if [ -n "$attachment_id" ] && [ "$attachment_id" != "None" ]; then
        detach_status=0
        detach_err=$($AWS ec2 detach-network-interface --attachment-id "$attachment_id" --force 2>&1) || detach_status=$?
        if [ "$detach_status" -ne 0 ]; then
            case "$detach_err" in
                *InvalidAttachmentID.NotFound*|*is\ not\ attached*|*not\ currently\ attached*|*OperationNotPermitted*)
                    echo "Attachment ${attachment_id} cannot be detached."
                    ;;
                *)
                    echo "Could not detach ${attachment_id}: ${detach_err}" >&2
                    exit 1
                    ;;
            esac
        fi
    fi
    delete_status=0
    delete_err=$($AWS ec2 delete-network-interface --network-interface-id "$eni_id" 2>&1) || delete_status=$?
    if [ "$delete_status" -ne 0 ]; then
        case "$delete_err" in
            *InvalidNetworkInterfaceID.NotFound*)
                echo "Network interface ${eni_id} was already gone."
                ;;
            *)
                echo "Could not delete ${eni_id}: ${delete_err}" >&2
                exit 1
                ;;
        esac
    else
        echo "Deleted primary interface ${eni_id}."
    fi
done
