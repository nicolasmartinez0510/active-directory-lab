# Windows EC2 instances for the lab. Public addresses and RDP exposure are not
# configurable. DC02 is reserved, and deployed only when enable_dc02 is true.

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
  base_instances = {
    dc01 = {
      name               = "DC01"
      role               = "domain-controller"
      private_ip         = var.dc01_private_ip
      security_group_key = "domain_controller"
    }
    client01 = {
      name               = "CLIENT01"
      role               = "member-server"
      private_ip         = var.client01_private_ip
      security_group_key = "member"
    }
  }

  dc02_instance = {
    dc02 = {
      name               = "DC02"
      role               = "domain-controller"
      private_ip         = var.dc02_private_ip
      security_group_key = "domain_controller"
    }
  }

  instances               = merge(local.base_instances, var.enable_dc02 ? local.dc02_instance : {})
  subnet_prefix           = tonumber(split("/", var.subnet_cidr)[1])
  create_dc02_reservation = var.reserve_dc02_ip && !var.enable_dc02
  managed_ips             = concat([for inst in values(local.instances) : inst.private_ip], local.create_dc02_reservation ? [var.dc02_private_ip] : [])
}

resource "terraform_data" "ip_guard" {
  input = join(",", local.managed_ips)

  lifecycle {
    precondition {
      condition = length(local.managed_ips) == length(distinct(local.managed_ips)) && alltrue([
        for ip in local.managed_ips : (
          cidrhost("${ip}/${local.subnet_prefix}", 0) == cidrhost(var.subnet_cidr, 0) &&
          ip != cidrhost(var.subnet_cidr, 0) &&
          ip != cidrhost(var.subnet_cidr, -1)
        )
      ])
      error_message = "Every lab address must be unique and inside ${var.subnet_cidr}."
    }
  }
}

resource "aws_network_interface" "dc02_reservation" {
  count           = local.create_dc02_reservation ? 1 : 0
  subnet_id       = var.subnet_id
  private_ips     = [var.dc02_private_ip]
  security_groups = [var.security_group_ids["domain_controller"]]
  description     = "Address reservation for a future DC02. No instance is attached."

  tags = merge(var.tags, {
    Name         = "${var.name_prefix}-dc02-reservation"
    LabComponent = "compute"
    Role         = "reserved-domain-controller"
    ComputerName = "DC02"
  })
}

# The address lives on this interface, not in a RunInstances private-IP request.
# LocalStack 4.14 keeps that request allocated on the terminated instance, so
# the replacement call answers "IP already in use" until the simulator is
# recreated. Reattaching this interface succeeds there and on AWS.
resource "aws_network_interface" "primary" {
  for_each        = local.instances
  subnet_id       = var.subnet_id
  private_ips     = [each.value.private_ip]
  security_groups = [var.security_group_ids[each.value.security_group_key]]
  description     = "${each.value.name} primary interface."

  tags = merge(var.tags, {
    Name         = "${var.name_prefix}-${lower(each.value.name)}-eni"
    LabComponent = "compute"
    Role         = each.value.role
    ComputerName = each.value.name
  })

  depends_on = [aws_network_interface.dc02_reservation, terraform_data.ip_guard]
}

resource "aws_instance" "this" {
  for_each = local.instances

  ami                     = var.ami_id
  instance_type           = var.instance_type
  iam_instance_profile    = var.iam_instance_profile_name
  monitoring              = false
  disable_api_termination = false

  # primary_network_interface cannot set delete_on_termination in provider
  # 6.74.0. This block keeps the interface when the instance is replaced.
  network_interface {
    device_index          = 0
    network_interface_id  = aws_network_interface.primary[each.key].id
    delete_on_termination = false
  }

  # LocalStack 4.14 rejects the follow-up calls Terraform makes for these blocks.
  # Real AWS keeps both protections through the environment composition.
  dynamic "metadata_options" {
    for_each = var.enforce_imdsv2 ? [1] : []
    content {
      http_endpoint = "enabled"
      http_tokens   = "required"
    }
  }

  dynamic "credit_specification" {
    for_each = var.limit_cpu_credits ? [1] : []
    content {
      cpu_credits = "standard"
    }
  }

  root_block_device {
    volume_type           = var.root_volume_type
    volume_size           = var.root_volume_size
    encrypted             = var.ebs_encrypted
    delete_on_termination = true
  }

  tags = merge(var.tags, {
    Name         = "${var.name_prefix}-${lower(each.value.name)}"
    LabComponent = "compute"
    Role         = each.value.role
    ComputerName = each.value.name
  })

  # LocalStack 4.14 reports root encryption differently from the request and
  # that difference forces a new instance. The security groups are on the
  # primary interface, whose group list remains authoritative.
  # LocalStack reports associate_public_ip_address differently and would
  # otherwise replace the instance on every plan. The value is still false
  # in configuration, and the interface is created without a public address.
  lifecycle {
    ignore_changes = [
      associate_public_ip_address,
      root_block_device[0].encrypted,
    ]
  }

  # No user data is supplied. Bootstrap credentials never belong in instance metadata.
}
