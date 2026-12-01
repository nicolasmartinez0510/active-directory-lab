#!/bin/sh
# LocalStack Community keeps the primary network interface after an instance is
# terminated, so the next RunInstances call reports that the private IP is in use.
# This releases only lab addresses whose interface is not in Terraform state and
# whose instance is already terminated or gone.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

STATE="$ROOT/terraform/environments/local/terraform.tfstate"
if [ ! -f "$STATE" ]; then
    exit 0
fi

export AWS_ENDPOINT_URL="${TF_VAR_localstack_endpoint}"
AWS="aws --endpoint-url ${TF_VAR_localstack_endpoint} --region ${AWS_DEFAULT_REGION}"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

terraform -chdir="$ROOT/terraform/environments/local" state pull >"$WORK/state.json"
$AWS ec2 describe-network-interfaces --output json >"$WORK/enis.json"
$AWS ec2 describe-instances --output json >"$WORK/instances.json"

python3 - "$WORK" <<'PY' >"$WORK/stale.tsv"
import json
import sys

work = sys.argv[1]
state = json.load(open(work + "/state.json"))
enis = json.load(open(work + "/enis.json")).get("NetworkInterfaces", [])
reservations = json.load(open(work + "/instances.json")).get("Reservations", [])
tracked = set()
for resource in state.get("resources", []):
    if resource.get("type") not in ("aws_instance", "aws_network_interface"):
        continue
    for instance in resource.get("instances", []):
        attributes = instance.get("attributes") or {}
        if attributes.get("id"):
            tracked.add(attributes["id"])

terminated = set()
for reservation in reservations:
    for instance in reservation.get("Instances", []):
        if instance.get("State", {}).get("Name") in ("terminated", "shutting-down"):
            terminated.add(instance["InstanceId"])

lab_ips = {"10.100.1.10", "10.100.1.11", "10.100.1.20"}
for eni in enis:
    eni_id = eni.get("NetworkInterfaceId")
    ip = eni.get("PrivateIpAddress")
    if ip not in lab_ips or eni_id in tracked:
        continue
    attachment = eni.get("Attachment") or {}
    instance_id = attachment.get("InstanceId")
    if instance_id and instance_id not in terminated:
        continue
    print(f"{eni_id}\t{attachment.get('AttachmentId', '')}")
PY

if [ ! -s "$WORK/stale.tsv" ]; then
    :
else
    while IFS=$(printf '\t') read -r eni_id attachment_id; do
        [ -n "$eni_id" ] || continue
        echo "Releasing stale LocalStack address on ${eni_id}."
        if [ -n "$attachment_id" ]; then
            detach_status=0
            detach_err=$($AWS ec2 detach-network-interface --attachment-id "$attachment_id" --force 2>&1) || detach_status=$?
            if [ "$detach_status" -ne 0 ]; then
                case "$detach_err" in
                    *InvalidAttachmentID.NotFound*|*is\ not\ attached*|*not\ currently\ attached*|*OperationNotPermitted*)
                        echo "Attachment ${attachment_id} cannot be detached; deleting the interface directly."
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
        fi
    done <"$WORK/stale.tsv"
fi

# A terminated instance can keep displaying its old address after the interface
# has been removed or reattached. RunInstances with PrivateIpAddress then retries
# until timeout, but CreateNetworkInterface and RunInstances with that interface
# succeed. Block only when the address is reserved and no interface owns it.
$AWS ec2 describe-network-interfaces --output json >"$WORK/enis.json"
$AWS ec2 describe-instances --output json >"$WORK/instances.json"
python3 - "$WORK/instances.json" "$WORK/enis.json" <<'PY'
import json
import sys

instances = json.load(open(sys.argv[1]))
enis = json.load(open(sys.argv[2]))
held = set()
for reservation in instances.get("Reservations", []):
    for instance in reservation.get("Instances", []):
        if instance.get("State", {}).get("Name") not in ("terminated", "shutting-down"):
            continue
        ip = instance.get("PrivateIpAddress")
        if ip in {"10.100.1.10", "10.100.1.11", "10.100.1.20"}:
            held.add(ip)
owned = {
    eni.get("PrivateIpAddress")
    for eni in enis.get("NetworkInterfaces", [])
    if eni.get("PrivateIpAddress") in held
}
missing = sorted(held - owned)
if missing:
    sys.stderr.write(
        "Terminated instances still display %s. CreateNetworkInterface can allocate those addresses again.\n"
        % ", ".join(missing)
    )
elif held:
    sys.stdout.write(
        "Terminated instances still display %s. The persistent interfaces own those addresses.\n"
        % ", ".join(sorted(held))
    )
PY
