variable "name_prefix" {
  description = "Prefix for resource names. Example: adlab-local."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix))
    error_message = "name_prefix must be 2-21 characters, lowercase, and start with a letter."
  }
}

variable "vpc_cidr" {
  description = "RFC1918 CIDR for the lab VPC."
  type        = string

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr must be a valid IPv4 CIDR."
  }
}

variable "subnet_cidr" {
  description = "Private subnet CIDR contained by the VPC."
  type        = string

  validation {
    condition     = can(cidrhost(var.subnet_cidr, 0))
    error_message = "subnet_cidr must be a valid IPv4 CIDR."
  }
}

variable "availability_zone" {
  description = "Availability zone for the private subnet."
  type        = string

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9][a-z]$", var.availability_zone))
    error_message = "availability_zone must look like us-east-1a."
  }
}

variable "domain_name" {
  description = "Lab DNS name published through VPC DHCP options. Must stay in the .test namespace."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]+(\\.[a-z0-9-]+)+\\.test$", var.domain_name))
    error_message = "domain_name must be an RFC 2606 .test name, for example ad.empresa.test."
  }
}

variable "domain_controller_ip" {
  description = "Private address of DC01. VPC DHCP options point DNS clients here."
  type        = string

  validation {
    condition     = can(cidrhost("${var.domain_controller_ip}/32", 0))
    error_message = "domain_controller_ip must be an IPv4 address."
  }
}

variable "enable_dns_support" {
  description = "VPC DNS resolution. Required by the lab and forced on."
  type        = bool
  default     = true

  validation {
    condition     = var.enable_dns_support
    error_message = "VPC DNS resolution must stay enabled."
  }
}

variable "enable_dns_hostnames" {
  description = "VPC DNS hostnames. Required by the lab and forced on."
  type        = bool
  default     = true

  validation {
    condition     = var.enable_dns_hostnames
    error_message = "VPC DNS hostnames must stay enabled."
  }
}

variable "tags" {
  description = "Tags applied to every network resource."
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
