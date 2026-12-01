variable "name_prefix" {
  description = "Prefix for local resource names."
  type        = string
  default     = "adlab-local"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix))
    error_message = "name_prefix must be 2-21 characters, lowercase, and start with a letter."
  }
}

variable "region" {
  description = "Region passed to LocalStack. No real AWS region is contacted."
  type        = string
  default     = "us-east-1"

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", var.region))
    error_message = "region must look like us-east-1."
  }
}

variable "localstack_endpoint" {
  description = "LocalStack edge endpoint. Only localhost on port 4566 is accepted."
  type        = string
  default     = "http://127.0.0.1:4566"

  validation {
    condition     = can(regex("^http://(localhost|127\\.0\\.0\\.1):4566$", var.localstack_endpoint))
    error_message = "localstack_endpoint must be http://127.0.0.1:4566 or http://localhost:4566."
  }
}

variable "execution_target" {
  description = "Safety latch. The local environment cannot be retargeted."
  type        = string
  default     = "localstack"

  validation {
    condition     = var.execution_target == "localstack"
    error_message = "execution_target must remain localstack."
  }
}

variable "vpc_cidr" {
  description = "Lab VPC CIDR."
  type        = string
  default     = "10.100.0.0/16"

  validation {
    condition     = var.vpc_cidr == "10.100.0.0/16"
    error_message = "The local lab VPC must use 10.100.0.0/16."
  }
}

variable "subnet_cidr" {
  description = "Lab private subnet CIDR."
  type        = string
  default     = "10.100.1.0/24"

  validation {
    condition     = var.subnet_cidr == "10.100.1.0/24"
    error_message = "The local lab subnet must use 10.100.1.0/24."
  }
}

variable "availability_zone" {
  description = "Availability zone accepted by LocalStack."
  type        = string
  default     = "us-east-1a"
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

variable "ebs_encrypted" {
  description = "Root volume encryption. Must stay false in LocalStack Community."
  type        = bool
  default     = false
}

variable "reserve_dc02_ip" {
  description = "Reserve 10.100.1.11 for a future DC02."
  type        = bool
  default     = true
}

variable "enable_dc02" {
  description = "Deploy DC02. The first stage leaves this false."
  type        = bool
  default     = false

  validation {
    condition     = var.enable_dc02 == false
    error_message = "DC02 stays undeployed in the local stage. Remove this guard only when that deployment is intentional."
  }
}
