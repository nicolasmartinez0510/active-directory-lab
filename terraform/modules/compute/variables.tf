variable "name_prefix" {
  description = "Prefix used in Name tags."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix))
    error_message = "name_prefix must be 2-21 characters, lowercase, and start with a letter."
  }
}

variable "subnet_id" {
  description = "Private subnet that hosts the instances."
  type        = string
}

variable "subnet_cidr" {
  description = "CIDR of subnet_id, used to reject addresses outside the subnet."
  type        = string

  validation {
    condition     = can(cidrhost(var.subnet_cidr, 0))
    error_message = "subnet_cidr must be a valid IPv4 CIDR."
  }
}

variable "ami_id" {
  description = "Windows Server AMI in AWS, or a caller-supplied fictitious AMI in LocalStack."
  type        = string

  validation {
    condition     = can(regex("^ami-[0-9a-f]{8}$|^ami-[0-9a-f]{17}$", var.ami_id))
    error_message = "ami_id must be an AMI identifier."
  }
}

variable "instance_type" {
  description = "AWS instance type. The lab standard is t3.medium."
  type        = string
  default     = "t3.medium"

  validation {
    condition     = var.instance_type == "t3.medium"
    error_message = "This lab standardizes on t3.medium. Review docs/cost-management.md before changing the validation."
  }
}

variable "root_volume_size" {
  description = "Root EBS volume size in GiB."
  type        = number
  default     = 60

  validation {
    condition     = var.root_volume_size >= 60 && var.root_volume_size <= 200
    error_message = "root_volume_size must stay between 60 and 200 GiB."
  }
}

variable "root_volume_type" {
  description = "Root EBS volume type."
  type        = string
  default     = "gp3"

  validation {
    condition     = var.root_volume_type == "gp3"
    error_message = "root_volume_type must be gp3."
  }
}

variable "enforce_imdsv2" {
  description = "Require IMDSv2. Disabled only for the LocalStack compatibility path."
  type        = bool
  default     = true
}

variable "limit_cpu_credits" {
  description = "Use standard CPU credits. Disabled only when the target API cannot read the setting."
  type        = bool
  default     = true
}

variable "ebs_encrypted" {
  description = "Encrypt the root volume. Required in real AWS and disabled for LocalStack Community."
  type        = bool
}

variable "iam_instance_profile_name" {
  description = "Instance profile that grants Session Manager permissions."
  type        = string
}

variable "security_group_ids" {
  description = "Security group ids keyed by domain_controller and member."
  type        = map(string)

  validation {
    condition     = contains(keys(var.security_group_ids), "domain_controller") && contains(keys(var.security_group_ids), "member")
    error_message = "security_group_ids must contain domain_controller and member."
  }
}

variable "dc01_private_ip" {
  description = "Private address of DC01."
  type        = string
  default     = "10.100.1.10"

  validation {
    condition     = can(cidrhost("${var.dc01_private_ip}/32", 0))
    error_message = "dc01_private_ip must be an IPv4 address."
  }
}

variable "client01_private_ip" {
  description = "Private address of CLIENT01."
  type        = string
  default     = "10.100.1.20"

  validation {
    condition     = can(cidrhost("${var.client01_private_ip}/32", 0))
    error_message = "client01_private_ip must be an IPv4 address."
  }
}

variable "dc02_private_ip" {
  description = "Private address reserved for a future DC02."
  type        = string
  default     = "10.100.1.11"

  validation {
    condition     = can(cidrhost("${var.dc02_private_ip}/32", 0))
    error_message = "dc02_private_ip must be an IPv4 address."
  }
}

variable "reserve_dc02_ip" {
  description = "Reserve the DC02 address with an unattached network interface."
  type        = bool
  default     = true
}

variable "enable_dc02" {
  description = "Create the DC02 instance. Left false until a second domain controller is intentionally deployed."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to compute resources."
  type        = map(string)

  validation {
    condition = alltrue([
      contains(keys(var.tags), "Project"),
      contains(keys(var.tags), "ManagedBy"),
      contains(keys(var.tags), "Environment"),
      var.tags["Project"] == "active-directory-lab",
      var.tags["ManagedBy"] == "terraform",
      contains(["local", "aws", "test"], var.tags["Environment"])
    ])
    error_message = "tags must identify Project=active-directory-lab, ManagedBy=terraform, and Environment local, aws, or test."
  }
}
