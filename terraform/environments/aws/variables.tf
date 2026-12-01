variable "name_prefix" {
  description = "Prefix for AWS resource names."
  type        = string
  default     = "adlab-aws"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix))
    error_message = "name_prefix must be 2-21 characters, lowercase, and start with a letter."
  }
}

variable "region" {
  description = "AWS region selected explicitly for this lab."
  type        = string

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", var.region))
    error_message = "region must look like us-east-1."
  }
}

variable "aws_profile" {
  description = "Named AWS CLI profile. There is no default."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9+=,._@-]{1,64}$", var.aws_profile))
    error_message = "aws_profile must be an explicit profile name."
  }
}

variable "expected_account_id" {
  description = "AWS account that this lab is allowed to plan."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.expected_account_id)) && var.expected_account_id != "000000000000"
    error_message = "expected_account_id must be the 12-digit target account. 000000000000 is reserved for LocalStack."
  }
}

variable "allow_real_aws" {
  description = "Second latch required before a real AWS plan is accepted."
  type        = bool
  default     = false
}

variable "vpc_cidr" {
  description = "Lab VPC CIDR."
  type        = string
  default     = "10.100.0.0/16"

  validation {
    condition     = var.vpc_cidr == "10.100.0.0/16"
    error_message = "The AWS lab VPC must use 10.100.0.0/16."
  }
}

variable "subnet_cidr" {
  description = "Lab private subnet CIDR."
  type        = string
  default     = "10.100.1.0/24"

  validation {
    condition     = var.subnet_cidr == "10.100.1.0/24"
    error_message = "The AWS lab subnet must use 10.100.1.0/24."
  }
}

variable "availability_zone" {
  description = "Availability zone for the private subnet."
  type        = string
}

variable "domain_name" {
  description = "Lab domain published by DHCP options."
  type        = string
  default     = "ad.empresa.test"
}

variable "domain_controller_ip" {
  description = "DC01 address."
  type        = string
  default     = "10.100.1.10"
}

variable "ami_id" {
  description = "Optional AMI override. Null resolves the current Windows Server 2022 English full base AMI."
  type        = string
  default     = null

  validation {
    condition     = var.ami_id == null || can(regex("^ami-[0-9a-f]{8}$|^ami-[0-9a-f]{17}$", var.ami_id))
    error_message = "ami_id must be null or an AMI identifier."
  }
}

variable "ebs_encrypted" {
  description = "Root volume encryption. Required in this environment."
  type        = bool
  default     = true
}

variable "attach_aws_managed_ssm_policy" {
  description = "Attach AmazonSSMManagedInstanceCore in addition to the lab policy."
  type        = bool
  default     = true
}

variable "reserve_dc02_ip" {
  description = "Reserve 10.100.1.11 for a future DC02."
  type        = bool
  default     = true
}

variable "enable_dc02" {
  description = "Deploy DC02. The prepared configuration leaves this false."
  type        = bool
  default     = false
}

variable "https_egress_cidrs" {
  description = "Optional constrained HTTPS destinations. Keep empty until a connectivity design is selected."
  type        = list(string)
  default     = []
}
