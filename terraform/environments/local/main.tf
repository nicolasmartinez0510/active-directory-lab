locals {
  common_tags = {
    Project     = "active-directory-lab"
    Environment = "local"
    ManagedBy   = "terraform"
    Repository  = "active-directory-lab"
  }
}

resource "terraform_data" "localstack_guard" {
  lifecycle {
    precondition {
      condition     = var.execution_target == "localstack" && !var.ebs_encrypted && !var.enable_dc02
      error_message = "Refusing to plan the local environment unless it targets LocalStack, leaves EBS encryption off, and does not deploy DC02."
    }
  }
}

resource "aws_ami" "placeholder" {
  name                = "${var.name_prefix}-windows-placeholder"
  description         = "Fictitious image accepted by LocalStack. It does not contain Windows Server."
  root_device_name    = "/dev/sda1"
  virtualization_type = "hvm"

  ebs_block_device {
    device_name = "/dev/sda1"
    volume_size = 60
  }

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-windows-placeholder", LabComponent = "compute" })

  # Community 4.14 rewrites architecture, boot mode, ENA and the EBS mapping on
  # read. Planning those differences replaces the AMI on every run, and the
  # instances with it, while the old private addresses stay allocated.
  lifecycle {
    ignore_changes = [
      architecture,
      boot_mode,
      ena_support,
      sriov_net_support,
      virtualization_type,
      ebs_block_device,
    ]
  }
}

module "network" {
  source               = "../../modules/network"
  name_prefix          = var.name_prefix
  vpc_cidr             = var.vpc_cidr
  subnet_cidr          = var.subnet_cidr
  availability_zone    = var.availability_zone
  domain_name          = var.domain_name
  domain_controller_ip = var.domain_controller_ip
  tags                 = local.common_tags
}

module "security" {
  source      = "../../modules/security"
  name_prefix = var.name_prefix
  vpc_id      = module.network.vpc_id
  tags        = local.common_tags
}

module "iam" {
  source                        = "../../modules/iam"
  name_prefix                   = var.name_prefix
  attach_aws_managed_ssm_policy = false
  tags                          = local.common_tags
}

module "compute" {
  source                    = "../../modules/compute"
  name_prefix               = var.name_prefix
  subnet_id                 = module.network.subnet_id
  subnet_cidr               = module.network.subnet_cidr
  ami_id                    = aws_ami.placeholder.id
  enforce_imdsv2            = false
  limit_cpu_credits         = false
  ebs_encrypted             = var.ebs_encrypted
  iam_instance_profile_name = module.iam.instance_profile_name
  reserve_dc02_ip           = var.reserve_dc02_ip
  enable_dc02               = var.enable_dc02
  security_group_ids = {
    domain_controller = module.security.domain_controller_security_group_id
    member            = module.security.member_security_group_id
  }
  tags = local.common_tags
}

# LocalStack Community 4.14 accepts TagSpecifications on CreateDhcpOptions and
# then discards them. The provider does not call CreateTags on that create
# path, so the next refresh sees no tags and plans the same in-place update
# forever. CreateTags persists the declared map, and a later refresh matches.
# The shared module still sends the tags on create for real AWS. This
# supplement runs only after the local DHCP options exist.
resource "terraform_data" "localstack_dhcp_tags" {
  triggers_replace = {
    dhcp_options_id = module.network.dhcp_options_id
    tags            = jsonencode(module.network.dhcp_tags)
  }

  provisioner "local-exec" {
    interpreter = ["sh", "-c"]
    command     = "sh \"${path.module}/../../../scripts/local/ensure-dhcp-tags.sh\""
    environment = {
      DHCP_OPTIONS_ID = module.network.dhcp_options_id
      DHCP_TAGS_JSON  = jsonencode(module.network.dhcp_tags)
    }
  }
}
