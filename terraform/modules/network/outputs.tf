output "vpc_id" {
  description = "Identifier of the lab VPC."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "IPv4 CIDR applied to the lab VPC."
  value       = aws_vpc.this.cidr_block
}

output "subnet_id" {
  description = "Identifier of the private subnet."
  value       = aws_subnet.private.id
}

output "subnet_cidr" {
  description = "IPv4 CIDR applied to the private subnet."
  value       = aws_subnet.private.cidr_block
}

output "availability_zone" {
  description = "Availability zone of the private subnet."
  value       = aws_subnet.private.availability_zone
}

output "route_table_id" {
  description = "Route table associated with the private subnet. It has no default route."
  value       = aws_route_table.private.id
}

output "map_public_ip_on_launch" {
  description = "Whether the subnet assigns public addresses. Always false in this lab."
  value       = aws_subnet.private.map_public_ip_on_launch
}

output "dns_support_enabled" {
  description = "Whether VPC DNS resolution is enabled."
  value       = aws_vpc.this.enable_dns_support
}

output "dns_hostnames_enabled" {
  description = "Whether VPC DNS hostnames are enabled."
  value       = aws_vpc.this.enable_dns_hostnames
}

output "dhcp_options_id" {
  description = "DHCP options that direct clients to the lab domain and DC01."
  value       = aws_vpc_dhcp_options.ad.id
}

output "domain_name" {
  description = "Domain name published by DHCP options."
  value       = aws_vpc_dhcp_options.ad.domain_name
}

output "domain_name_servers" {
  description = "DNS servers published by DHCP options."
  value       = aws_vpc_dhcp_options.ad.domain_name_servers
}

output "dhcp_tags" {
  description = "Tags declared on the DHCP options set. This is the configuration map, not the value last read from the API."
  value       = local.dhcp_tags
}
