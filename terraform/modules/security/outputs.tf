output "domain_controller_security_group_id" {
  description = "Security group for domain controllers."
  value       = aws_security_group.domain_controller.id
}

output "member_security_group_id" {
  description = "Security group for member servers."
  value       = aws_security_group.member.id
}

output "domain_controller_ingress_ports" {
  description = "Ports accepted by domain controllers from members and peer controllers."
  value = {
    for key, rule in local.domain_controller_ports : key => {
      protocol  = rule.protocol
      from_port = rule.from_port
      to_port   = rule.to_port
    }
  }
}

output "member_ingress_ports" {
  description = "Ports accepted by members from domain controllers."
  value = {
    for key, rule in local.member_ports : key => {
      protocol  = rule.protocol
      from_port = rule.from_port
      to_port   = rule.to_port
    }
  }
}

output "https_egress_cidrs" {
  description = "Constrained HTTPS destinations. Empty unless the caller opted in."
  value       = var.https_egress_cidrs
}

output "ingress_ipv4_cidrs" {
  description = "IPv4 CIDRs used by ingress rules. The lab rules reference security groups, so this stays empty."
  value = distinct(concat(
    flatten([for rule in values(aws_security_group_rule.dc_from_member) : coalesce(rule.cidr_blocks, [])]),
    flatten([for rule in values(aws_security_group_rule.dc_from_self) : coalesce(rule.cidr_blocks, [])]),
    flatten([for rule in values(aws_security_group_rule.member_from_dc) : coalesce(rule.cidr_blocks, [])])
  ))
}
