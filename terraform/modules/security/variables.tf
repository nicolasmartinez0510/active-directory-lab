variable "name_prefix" {
  description = "Prefix for security group names."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix))
    error_message = "name_prefix must be 2-21 characters, lowercase, and start with a letter."
  }
}

variable "vpc_id" {
  description = "VPC that owns the security groups."
  type        = string
}

variable "https_egress_cidrs" {
  description = "Optional constrained HTTPS destinations. Empty by default. World-wide CIDRs are rejected."
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for cidr in var.https_egress_cidrs : can(cidrhost(cidr, 0)) && cidr != "0.0.0.0/0" && cidr != "::/0"
    ])
    error_message = "https_egress_cidrs must contain valid CIDRs and cannot include 0.0.0.0/0 or ::/0."
  }
}

variable "tags" {
  description = "Tags applied to every security group."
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
