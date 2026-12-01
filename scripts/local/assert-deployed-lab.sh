#!/bin/sh
# Verify the simulated lab after a LocalStack apply. This never calls real AWS.
# --allow-stopped accepts instances that LocalStack has stopped or is restarting.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

state_filter="pending,running"
if [ "${1:-}" = "--allow-stopped" ]; then
    state_filter="pending,running,stopped,stopping,starting"
elif [ -n "${1:-}" ]; then
    echo "Usage: assert-deployed-lab.sh [--allow-stopped]" >&2
    exit 1
fi

export AWS_ENDPOINT_URL="${TF_VAR_localstack_endpoint}"
AWS="aws --endpoint-url ${TF_VAR_localstack_endpoint} --region ${AWS_DEFAULT_REGION}"

vpc_id=$($AWS ec2 describe-vpcs \
    --filters Name=tag:Project,Values=active-directory-lab Name=cidr,Values=10.100.0.0/16 \
    --query 'Vpcs[0].VpcId' --output text)
if [ -z "$vpc_id" ] || [ "$vpc_id" = "None" ]; then
    echo "LocalStack did not return the lab VPC." >&2
    exit 1
fi

subnet_cidr=$($AWS ec2 describe-subnets \
    --filters Name=vpc-id,Values="$vpc_id" \
    --query 'Subnets[0].CidrBlock' --output text)
if [ "$subnet_cidr" != "10.100.1.0/24" ]; then
    echo "Private subnet CIDR is '$subnet_cidr', expected 10.100.1.0/24." >&2
    exit 1
fi

public_map=$($AWS ec2 describe-subnets \
    --filters Name=vpc-id,Values="$vpc_id" \
    --query 'Subnets[0].MapPublicIpOnLaunch' --output text)
if [ "$public_map" != "False" ] && [ "$public_map" != "false" ]; then
    echo "The subnet maps public addresses." >&2
    exit 1
fi

routes=$($AWS ec2 describe-route-tables \
    --filters Name=vpc-id,Values="$vpc_id" \
    --query 'length(RouteTables[].Routes[?DestinationCidrBlock==`0.0.0.0/0`][])' --output text)
if [ "$routes" != "0" ]; then
    echo "A default route to 0.0.0.0/0 exists in the lab VPC." >&2
    exit 1
fi

world=$($AWS ec2 describe-security-groups \
    --filters Name=vpc-id,Values="$vpc_id" \
    --query 'length(SecurityGroups[].IpPermissions[].IpRanges[?CidrIp==`0.0.0.0/0`][])' --output text)
if [ "$world" != "0" ]; then
    echo "A security group allows ingress from 0.0.0.0/0." >&2
    exit 1
fi

dc_ip=$($AWS ec2 describe-instances \
    --filters Name=tag:ComputerName,Values=DC01 Name=instance-state-name,Values="$state_filter" \
    --query 'Reservations[].Instances[].PrivateIpAddress' --output text)
client_ip=$($AWS ec2 describe-instances \
    --filters Name=tag:ComputerName,Values=CLIENT01 Name=instance-state-name,Values="$state_filter" \
    --query 'Reservations[].Instances[].PrivateIpAddress' --output text)
if [ "$dc_ip" != "10.100.1.10" ] || [ "$client_ip" != "10.100.1.20" ]; then
    echo "Instance addresses were DC01='$dc_ip' CLIENT01='$client_ip'." >&2
    exit 1
fi

public_ip=$($AWS ec2 describe-instances \
    --filters Name=tag:Project,Values=active-directory-lab \
    --query 'Reservations[].Instances[].PublicIpAddress' --output text)
if [ -n "$public_ip" ] && [ "$public_ip" != "None" ]; then
    echo "A lab instance received a public address: $public_ip" >&2
    exit 1
fi

igw=$($AWS ec2 describe-internet-gateways \
    --filters Name=attachment.vpc-id,Values="$vpc_id" \
    --query 'length(InternetGateways)' --output text)
if [ "$igw" != "0" ]; then
    echo "The lab VPC has an Internet gateway." >&2
    exit 1
fi

dhcp_id=$($AWS ec2 describe-vpcs --vpc-ids "$vpc_id" --query 'Vpcs[0].DhcpOptionsId' --output text)
if [ -z "$dhcp_id" ] || [ "$dhcp_id" = "None" ] || [ "$dhcp_id" = "default" ]; then
    echo "The lab VPC is not associated with its DHCP options." >&2
    exit 1
fi

python3 - "$dhcp_id" "$vpc_id" <<'PY'
import json, os, subprocess, sys

dhcp_id, vpc_id = sys.argv[1:3]
endpoint = os.environ["TF_VAR_localstack_endpoint"]
region = os.environ["AWS_DEFAULT_REGION"]
base = ["aws", "--endpoint-url", endpoint, "--region", region, "--output", "json"]

def aws(*args):
    return json.loads(subprocess.check_output(base + list(args)))

options = aws("ec2", "describe-dhcp-options", "--dhcp-options-ids", dhcp_id)["DhcpOptions"][0]
config = {}
for item in options.get("DhcpConfigurations", []):
    values = [entry.get("Value", "") for entry in item.get("Values", [])]
    config[item["Key"]] = values
if config.get("domain-name") != ["ad.empresa.test"] or config.get("domain-name-servers") != ["10.100.1.10"]:
    sys.exit("DHCP options published %s." % config)
tags = {item["Key"]: item["Value"] for item in options.get("Tags") or []}
expected = {
    "Name": "adlab-local-dhcp",
    "LabComponent": "network",
    "Project": "active-directory-lab",
    "Environment": "local",
    "ManagedBy": "terraform",
    "Repository": "active-directory-lab",
}
missing = {key: value for key, value in expected.items() if tags.get(key) != value}
if missing:
    sys.exit("DHCP options tags are missing %s." % missing)

def interfaces(ip):
    body = aws("ec2", "describe-network-interfaces", "--filters", "Name=addresses.private-ip-address,Values=%s" % ip)
    return body.get("NetworkInterfaces", [])

for ip in ("10.100.1.10", "10.100.1.11", "10.100.1.20"):
    found = interfaces(ip)
    if len(found) != 1:
        sys.exit("Expected one interface at %s and found %s." % (ip, len(found)))

reservation = interfaces("10.100.1.11")[0]
if (reservation.get("Attachment") or {}).get("InstanceId"):
    sys.exit("The DC02 reservation is attached to an instance.")

groups = aws("ec2", "describe-security-groups", "--filters", "Name=vpc-id,Values=%s" % vpc_id)
by_name = {next((tag["Value"] for tag in sg.get("Tags") or [] if tag["Key"] == "Name"), ""): sg["GroupId"] for sg in groups["SecurityGroups"]}
expected_groups = {
    "10.100.1.10": by_name.get("adlab-local-sg-dc"),
    "10.100.1.20": by_name.get("adlab-local-sg-member"),
    "10.100.1.11": by_name.get("adlab-local-sg-dc"),
}
for ip, group_id in expected_groups.items():
    if not group_id:
        sys.exit("A lab security group name is missing.")
    attached = [group["GroupId"] for group in interfaces(ip)[0].get("Groups") or []]
    if group_id not in attached:
        sys.exit("Interface %s does not carry security group %s." % (ip, group_id))

volumes = aws("ec2", "describe-volumes", "--filters", "Name=tag:Project,Values=active-directory-lab", "Name=status,Values=available")
orphans = volumes.get("Volumes") or []
if orphans:
    sys.exit("Unattached lab volumes: %s." % ", ".join(volume["VolumeId"] for volume in orphans))
PY

echo "LocalStack lab resources match the private directory design."
