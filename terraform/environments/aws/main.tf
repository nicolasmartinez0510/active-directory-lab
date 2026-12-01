locals {
  common_tags = {
    Project     = "active-directory-lab"
    Environment = "aws"
    ManagedBy   = "terraform"
    Repository  = "active-directory-lab"
  }

  ami_id = var.ami_id != null ? var.ami_id : data.aws_ami.windows_2022[0].id
}

data "aws_caller_identity" "current" {}

data "aws_ami" "windows_2022" {
  count       = var.ami_id == null ? 1 : 0
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["Windows_Server-2022-English-Full-Base-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }
}

resource "terraform_data" "account_guard" {
  lifecycle {
    precondition {
      condition     = var.allow_real_aws
      error_message = "Set allow_real_aws = true only when you intend to plan this lab in the selected AWS account."
    }

    precondition {
      condition     = data.aws_caller_identity.current.account_id == var.expected_account_id
      error_message = "Refusing to plan: the authenticated account does not match expected_account_id."
    }

    precondition {
      condition     = var.ebs_encrypted
      error_message = "EBS encryption must stay enabled in the AWS environment."
    }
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
  source             = "../../modules/security"
  name_prefix        = var.name_prefix
  vpc_id             = module.network.vpc_id
  https_egress_cidrs = var.https_egress_cidrs
  tags               = local.common_tags
}

module "iam" {
  source                        = "../../modules/iam"
  name_prefix                   = var.name_prefix
  attach_aws_managed_ssm_policy = var.attach_aws_managed_ssm_policy
  tags                          = local.common_tags
}

module "compute" {
  source                    = "../../modules/compute"
  name_prefix               = var.name_prefix
  subnet_id                 = module.network.subnet_id
  subnet_cidr               = module.network.subnet_cidr
  ami_id                    = local.ami_id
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
