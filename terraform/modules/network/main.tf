# Private lab network. This module does not create an Internet gateway, a NAT
# gateway, a public subnet, or VPC endpoints.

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
  vpc_prefix    = tonumber(split("/", var.vpc_cidr)[1])
  subnet_prefix = tonumber(split("/", var.subnet_cidr)[1])
  vpc_network   = cidrhost(var.vpc_cidr, 0)
  subnet_in_vpc = (
    local.subnet_prefix > local.vpc_prefix &&
    cidrhost("${cidrhost(var.subnet_cidr, 0)}/${local.vpc_prefix}", 0) == local.vpc_network
  )
  vpc_is_rfc1918 = (
    cidrhost("${local.vpc_network}/8", 0) == "10.0.0.0" ||
    cidrhost("${local.vpc_network}/12", 0) == "172.16.0.0" ||
    cidrhost("${local.vpc_network}/16", 0) == "192.168.0.0"
  )
  dc_in_subnet = cidrhost("${var.domain_controller_ip}/${local.subnet_prefix}", 0) == cidrhost(var.subnet_cidr, 0)
  dc_is_host = (
    var.domain_controller_ip != cidrhost(var.subnet_cidr, 0) &&
    var.domain_controller_ip != cidrhost(var.subnet_cidr, -1)
  )
  dhcp_tags = merge(var.tags, {
    Name         = "${var.name_prefix}-dhcp"
    LabComponent = "network"
  })
}

resource "terraform_data" "cidr_guard" {
  input = var.subnet_cidr

  lifecycle {
    precondition {
      condition     = local.vpc_is_rfc1918 && local.subnet_in_vpc && local.dc_in_subnet && local.dc_is_host
      error_message = "VPC ${var.vpc_cidr} must be RFC1918, contain ${var.subnet_cidr}, and include the domain controller address ${var.domain_controller_ip} as a host address."
    }
  }
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = var.enable_dns_support
  enable_dns_hostnames = var.enable_dns_hostnames
  tags                 = merge(var.tags, { Name = "${var.name_prefix}-vpc", LabComponent = "network" })
}

resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.subnet_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = false
  tags                    = merge(var.tags, { Name = "${var.name_prefix}-subnet-private", LabComponent = "network", Tier = "private" })
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.name_prefix}-rt-private", LabComponent = "network" })
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

resource "aws_vpc_dhcp_options" "ad" {
  domain_name         = var.domain_name
  domain_name_servers = [var.domain_controller_ip]
  tags                = local.dhcp_tags
}

resource "aws_vpc_dhcp_options_association" "ad" {
  vpc_id          = aws_vpc.this.id
  dhcp_options_id = aws_vpc_dhcp_options.ad.id
}
