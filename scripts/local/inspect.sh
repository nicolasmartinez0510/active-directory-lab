#!/bin/sh
# Inventory the resources currently simulated for this lab.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/scripts/local/assert-local-boundary.sh"

export AWS_ENDPOINT_URL="${TF_VAR_localstack_endpoint}"

python3 - "$TF_VAR_localstack_endpoint" "$AWS_DEFAULT_REGION" <<'PY'
import json
import subprocess
import sys

endpoint, region = sys.argv[1:3]
base = ["aws", "--endpoint-url", endpoint, "--region", region, "--output", "json"]

def aws(*args):
    return json.loads(subprocess.check_output(base + list(args)))

def name_of(tags):
    for tag in tags or []:
        if tag.get("Key") == "Name":
            return tag.get("Value", "")
    return ""

print("endpoint=%s region=%s" % (endpoint, region))

vpcs = aws("ec2", "describe-vpcs").get("Vpcs", [])
print("vpcs=%s" % len(vpcs))
for vpc in vpcs:
    print("  vpc %s cidr=%s name=%s" % (vpc["VpcId"], vpc.get("CidrBlock"), name_of(vpc.get("Tags"))))

subnets = aws("ec2", "describe-subnets").get("Subnets", [])
print("subnets=%s" % len(subnets))
for subnet in subnets:
    print(
        "  subnet %s cidr=%s az=%s public_map=%s name=%s"
        % (subnet["SubnetId"], subnet.get("CidrBlock"), subnet.get("AvailabilityZone"), subnet.get("MapPublicIpOnLaunch"), name_of(subnet.get("Tags")))
    )

tables = aws("ec2", "describe-route-tables").get("RouteTables", [])
print("route_tables=%s" % len(tables))
for table in tables:
    destinations = [route.get("DestinationCidrBlock", route.get("GatewayId", "")) for route in table.get("Routes", [])]
    print("  route_table %s routes=%s name=%s" % (table["RouteTableId"], ",".join(destinations), name_of(table.get("Tags"))))

options = aws("ec2", "describe-dhcp-options").get("DhcpOptions", [])
print("dhcp_options=%s" % len(options))
for option in options:
    config = {}
    for item in option.get("DhcpConfigurations", []):
        config[item["Key"]] = ",".join(entry.get("Value", "") for entry in item.get("Values", []))
    tags = ",".join("%s=%s" % (tag["Key"], tag["Value"]) for tag in option.get("Tags") or [])
    print("  dhcp %s config=%s tags=%s" % (option["DhcpOptionsId"], config, tags or "-"))

groups = aws("ec2", "describe-security-groups").get("SecurityGroups", [])
print("security_groups=%s" % len(groups))
for group in groups:
    print(
        "  group %s name=%s ingress=%s egress=%s"
        % (group["GroupId"], group.get("GroupName"), len(group.get("IpPermissions") or []), len(group.get("IpPermissionsEgress") or []))
    )

interfaces = aws("ec2", "describe-network-interfaces").get("NetworkInterfaces", [])
print("network_interfaces=%s" % len(interfaces))
for interface in interfaces:
    attachment = interface.get("Attachment") or {}
    print(
        "  eni %s ip=%s status=%s instance=%s name=%s"
        % (
            interface["NetworkInterfaceId"],
            interface.get("PrivateIpAddress"),
            interface.get("Status"),
            attachment.get("InstanceId", "-"),
            name_of(interface.get("TagSet") or interface.get("Tags")),
        )
    )

reservations = aws("ec2", "describe-instances").get("Reservations", [])
instances = [instance for reservation in reservations for instance in reservation.get("Instances", [])]
print("instances=%s" % len(instances))
for instance in instances:
    print(
        "  instance %s state=%s private=%s public=%s name=%s"
        % (
            instance["InstanceId"],
            instance.get("State", {}).get("Name"),
            instance.get("PrivateIpAddress"),
            instance.get("PublicIpAddress") or "-",
            name_of(instance.get("Tags")),
        )
    )

volumes = aws("ec2", "describe-volumes").get("Volumes", [])
print("volumes=%s" % len(volumes))
for volume in volumes:
    print(
        "  volume %s state=%s size=%s encrypted=%s name=%s"
        % (volume["VolumeId"], volume.get("State"), volume.get("Size"), volume.get("Encrypted"), name_of(volume.get("Tags")))
    )

images = aws("ec2", "describe-images", "--owners", "self").get("Images", [])
print("owned_images=%s" % len(images))
for image in images:
    print("  image %s name=%s" % (image["ImageId"], image.get("Name")))

try:
    role = aws("iam", "get-role", "--role-name", "adlab-local-ssm")["Role"]
    print("iam_role=%s" % role["RoleName"])
    profile = aws("iam", "get-instance-profile", "--instance-profile-name", "adlab-local-ssm")["InstanceProfile"]
    print("instance_profile=%s roles=%s" % (profile["InstanceProfileName"], ",".join(item["RoleName"] for item in profile.get("Roles", []))))
except subprocess.CalledProcessError as error:
    sys.stderr.write(error.stderr.decode() if error.stderr else "IAM inventory failed.\n")
    sys.exit(1)
PY
