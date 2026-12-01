#!/bin/sh
# Recover a local lab whose simulator lost its resources while Terraform kept state.
# State is removed only after a fresh simulator has been observed empty.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

if [ "${CONFIRM:-}" != "local-reset" ]; then
    echo "Refusing to reset the local lab. Re-run with CONFIRM=local-reset." >&2
    exit 1
fi

COMPOSE_FILE="$ROOT/docker-compose.yml"
ENV_DIR="$ROOT/terraform/environments/local"
AWS_DIR="$ROOT/terraform/environments/aws"

project=$(docker compose -f "$COMPOSE_FILE" config --format json | python3 -c 'import json,sys; print(json.load(sys.stdin)["name"])')
if [ "$project" != "adlab" ]; then
    echo "Refusing to reset: Compose project is '$project', expected adlab." >&2
    exit 1
fi

if docker inspect adlab-localstack >/dev/null 2>&1; then
    label=$(docker inspect adlab-localstack --format '{{index .Config.Labels "com.docker.compose.project"}}')
    config_files=$(docker inspect adlab-localstack --format '{{index .Config.Labels "com.docker.compose.project.config_files"}}')
    if [ "$label" != "adlab" ]; then
        echo "Refusing to reset: container adlab-localstack belongs to project '$label'." >&2
        exit 1
    fi
    case "$config_files" in
        *"$COMPOSE_FILE"*) ;;
        *)
            echo "Refusing to reset: adlab-localstack was not created from $COMPOSE_FILE." >&2
            exit 1
            ;;
    esac
fi

backend_path=$(python3 - "$ENV_DIR/versions.tf" <<'PY'
import re
import sys

text = open(sys.argv[1], encoding="utf-8").read()
match = re.search(r'backend\s+"([^"]+)"\s*\{([^}]*)\}', text, re.S)
if not match:
    sys.exit("The local environment has no backend block.")
if match.group(1) != "local":
    sys.exit("Refusing to reset: backend is %s, not local." % match.group(1))
path_match = re.search(r'path\s*=\s*"([^"]+)"', match.group(2))
path = path_match.group(1) if path_match else "terraform.tfstate"
if path.startswith("/") or ".." in path.split("/"):
    sys.exit("Refusing to reset: backend path '%s' escapes the local environment." % path)
sys.stdout.write(path)
PY
)
state="$ENV_DIR/$backend_path"
case "$state" in
    "$ENV_DIR"/*) ;;
    *)
        echo "Refusing to reset: resolved state path '$state' is outside the local environment." >&2
        exit 1
        ;;
esac
if [ "$state" = "$AWS_DIR/terraform.tfstate" ] || [ "$state" = "$AWS_DIR/terraform.tfstate.backup" ]; then
    echo "Refusing to reset: the resolved path is the AWS state." >&2
    exit 1
fi

echo "Local state path: $state"
docker compose -f "$COMPOSE_FILE" up -d --wait --wait-timeout 180

export AWS_ENDPOINT_URL="${TF_VAR_localstack_endpoint}"
probe() {
    python3 - "$TF_VAR_localstack_endpoint" "$AWS_DEFAULT_REGION" <<'PY'
import json
import subprocess
import sys

endpoint, region = sys.argv[1:3]
base = ["aws", "--endpoint-url", endpoint, "--region", region, "--output", "json"]

def aws(*args):
    return json.loads(subprocess.check_output(base + list(args)))

def project_of(tags):
    for tag in tags or []:
        if tag.get("Key") == "Project":
            return tag.get("Value", "")
    return ""

lab = []
foreign = []
for vpc in aws("ec2", "describe-vpcs").get("Vpcs", []):
    bucket = lab if project_of(vpc.get("Tags")) == "active-directory-lab" or vpc.get("CidrBlock") == "10.100.0.0/16" else foreign
    if vpc.get("IsDefault"):
        continue
    bucket.append("vpc:" + vpc["VpcId"])
for reservation in aws("ec2", "describe-instances").get("Reservations", []):
    for instance in reservation.get("Instances", []):
        if instance.get("State", {}).get("Name") == "terminated":
            continue
        bucket = lab if project_of(instance.get("Tags")) == "active-directory-lab" else foreign
        bucket.append("instance:" + instance["InstanceId"])
for interface in aws("ec2", "describe-network-interfaces").get("NetworkInterfaces", []):
    ip = interface.get("PrivateIpAddress")
    if ip in {"10.100.1.10", "10.100.1.11", "10.100.1.20"} or project_of(interface.get("TagSet") or interface.get("Tags")) == "active-directory-lab":
        lab.append("eni:" + interface["NetworkInterfaceId"])
sys.stdout.write("lab=%s\nforeign=%s\n" % (len(lab), len(foreign)))
if foreign:
    sys.stderr.write("Simulator holds resources outside this lab: %s\n" % ", ".join(foreign))
    sys.exit(3)
if lab:
    sys.stderr.write("Simulator still has lab resources: %s\n" % ", ".join(lab))
    sys.exit(2)
PY
}

probe_status=0
probe || probe_status=$?
if [ "$probe_status" -eq 3 ]; then
    echo "Refusing to reset while LocalStack holds resources from outside this lab." >&2
    exit 1
fi
if [ "$probe_status" -eq 2 ]; then
    echo "Refusing to delete Terraform state while the simulated lab still exists." >&2
    echo "Destroy it with CONFIRM=local-destroy make local-destroy, or stop only this simulator after confirming the loss." >&2
    exit 1
fi
if [ "$probe_status" -ne 0 ]; then
    echo "Could not inspect LocalStack before reset." >&2
    exit 1
fi

docker compose -f "$COMPOSE_FILE" down --remove-orphans
docker compose -f "$COMPOSE_FILE" up -d --wait --wait-timeout 180
probe

if [ -f "$state" ]; then
    backup_dir="$ENV_DIR/state-backups"
    mkdir -p "$backup_dir"
    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    cp "$state" "$backup_dir/terraform.tfstate.$stamp"
    if [ -f "$state.backup" ]; then
        cp "$state.backup" "$backup_dir/terraform.tfstate.backup.$stamp"
    fi
    rm -f "$state" "$state.backup"
    echo "Backed up the local state to $backup_dir/terraform.tfstate.$stamp and removed the active copy."
else
    echo "No local state file was present at $state."
fi

sh "$ROOT/scripts/local/terraform.sh" init
echo "Local reset is complete. The simulator is empty and Terraform is initialized. Run make local-apply to rebuild."
