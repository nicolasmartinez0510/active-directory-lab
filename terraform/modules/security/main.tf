# Security groups for domain controllers and domain members.
# Ingress is limited to the peer security group. There is no path from 0.0.0.0/0.

terraform {
  required_version = ">= 1.11.0, < 2.0.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.74.0, < 7.0.0"
    }
  }
}

locals {
  # Microsoft port requirements for AD DS, DNS, Kerberos, LDAP, Global Catalog,
  # DFSR, and RPC. NetBIOS ports are intentionally omitted.
  domain_controller_ports = {
    dns-tcp      = { protocol = "tcp", from_port = 53, to_port = 53, description = "DNS TCP" }
    dns-udp      = { protocol = "udp", from_port = 53, to_port = 53, description = "DNS UDP" }
    kerberos-tcp = { protocol = "tcp", from_port = 88, to_port = 88, description = "Kerberos TCP" }
    kerberos-udp = { protocol = "udp", from_port = 88, to_port = 88, description = "Kerberos UDP" }
    ntp-udp      = { protocol = "udp", from_port = 123, to_port = 123, description = "W32Time NTP" }
    rpc-endpoint = { protocol = "tcp", from_port = 135, to_port = 135, description = "RPC endpoint mapper" }
    ldap-tcp     = { protocol = "tcp", from_port = 389, to_port = 389, description = "LDAP TCP" }
    ldap-udp     = { protocol = "udp", from_port = 389, to_port = 389, description = "LDAP UDP" }
    smb-tcp      = { protocol = "tcp", from_port = 445, to_port = 445, description = "SMB" }
    kpasswd-tcp  = { protocol = "tcp", from_port = 464, to_port = 464, description = "Kerberos password change TCP" }
    kpasswd-udp  = { protocol = "udp", from_port = 464, to_port = 464, description = "Kerberos password change UDP" }
    ldaps-tcp    = { protocol = "tcp", from_port = 636, to_port = 636, description = "LDAPS" }
    dfsr-tcp     = { protocol = "tcp", from_port = 5722, to_port = 5722, description = "DFSR replication" }
    gc-tcp       = { protocol = "tcp", from_port = 3268, to_port = 3268, description = "Global Catalog" }
    gcs-tcp      = { protocol = "tcp", from_port = 3269, to_port = 3269, description = "Global Catalog over SSL" }
    adws-tcp     = { protocol = "tcp", from_port = 9389, to_port = 9389, description = "Active Directory Web Services" }
    rpc-dynamic  = { protocol = "tcp", from_port = 49152, to_port = 65535, description = "RPC dynamic ports" }
  }

  member_ports = {
    rpc-endpoint = { protocol = "tcp", from_port = 135, to_port = 135, description = "RPC endpoint mapper" }
    smb-tcp      = { protocol = "tcp", from_port = 445, to_port = 445, description = "SMB" }
    rpc-dynamic  = { protocol = "tcp", from_port = 49152, to_port = 65535, description = "RPC dynamic ports" }
  }

  https_egress = {
    for pair in setproduct(["domain_controller", "member"], var.https_egress_cidrs) :
    "${pair[0]}-${replace(pair[1], "/", "-")}" => {
      role = pair[0]
      cidr = pair[1]
    }
  }
}

resource "aws_security_group" "domain_controller" {
  name        = "${var.name_prefix}-sg-dc"
  description = "Domain controller traffic for DNS, Kerberos, LDAP, SMB, RPC, and replication."
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name_prefix}-sg-dc", LabComponent = "security", Role = "domain-controller" })
}

resource "aws_security_group" "member" {
  name        = "${var.name_prefix}-sg-member"
  description = "Member servers that communicate with domain controllers."
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name_prefix}-sg-member", LabComponent = "security", Role = "member-server" })
}

resource "aws_security_group_rule" "dc_from_member" {
  for_each                 = local.domain_controller_ports
  type                     = "ingress"
  security_group_id        = aws_security_group.domain_controller.id
  source_security_group_id = aws_security_group.member.id
  protocol                 = each.value.protocol
  from_port                = each.value.from_port
  to_port                  = each.value.to_port
  description              = "Members to DC: ${each.value.description}"
}

resource "aws_security_group_rule" "dc_from_self" {
  for_each                 = local.domain_controller_ports
  type                     = "ingress"
  security_group_id        = aws_security_group.domain_controller.id
  source_security_group_id = aws_security_group.domain_controller.id
  protocol                 = each.value.protocol
  from_port                = each.value.from_port
  to_port                  = each.value.to_port
  description              = "DC to DC: ${each.value.description}"
}

resource "aws_security_group_rule" "member_from_dc" {
  for_each                 = local.member_ports
  type                     = "ingress"
  security_group_id        = aws_security_group.member.id
  source_security_group_id = aws_security_group.domain_controller.id
  protocol                 = each.value.protocol
  from_port                = each.value.from_port
  to_port                  = each.value.to_port
  description              = "DC to members: ${each.value.description}"
}

resource "aws_security_group_rule" "member_egress_to_dc" {
  for_each                 = local.domain_controller_ports
  type                     = "egress"
  security_group_id        = aws_security_group.member.id
  source_security_group_id = aws_security_group.domain_controller.id
  protocol                 = each.value.protocol
  from_port                = each.value.from_port
  to_port                  = each.value.to_port
  description              = "Members to DC: ${each.value.description}"
}

resource "aws_security_group_rule" "dc_egress_to_member" {
  for_each                 = local.member_ports
  type                     = "egress"
  security_group_id        = aws_security_group.domain_controller.id
  source_security_group_id = aws_security_group.member.id
  protocol                 = each.value.protocol
  from_port                = each.value.from_port
  to_port                  = each.value.to_port
  description              = "DC to members: ${each.value.description}"
}

resource "aws_security_group_rule" "dc_egress_to_self" {
  for_each                 = local.domain_controller_ports
  type                     = "egress"
  security_group_id        = aws_security_group.domain_controller.id
  source_security_group_id = aws_security_group.domain_controller.id
  protocol                 = each.value.protocol
  from_port                = each.value.from_port
  to_port                  = each.value.to_port
  description              = "DC to DC: ${each.value.description}"
}

resource "aws_security_group_rule" "https_egress" {
  for_each          = local.https_egress
  type              = "egress"
  security_group_id = each.value.role == "domain_controller" ? aws_security_group.domain_controller.id : aws_security_group.member.id
  protocol          = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_blocks       = [each.value.cidr]
  description       = "Constrained HTTPS egress for an explicitly configured destination."
}

check "no_world_ingress" {
  assert {
    condition = alltrue(concat(
      [for rule in values(aws_security_group_rule.dc_from_member) : !contains(coalesce(rule.cidr_blocks, []), "0.0.0.0/0")],
      [for rule in values(aws_security_group_rule.dc_from_self) : !contains(coalesce(rule.cidr_blocks, []), "0.0.0.0/0")],
      [for rule in values(aws_security_group_rule.member_from_dc) : !contains(coalesce(rule.cidr_blocks, []), "0.0.0.0/0")]
    ))
    error_message = "Ingress from 0.0.0.0/0 is forbidden."
  }
}
