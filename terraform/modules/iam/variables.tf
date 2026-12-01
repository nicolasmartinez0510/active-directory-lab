variable "name_prefix" {
  description = "Prefix for IAM names."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix))
    error_message = "name_prefix must be 2-21 characters, lowercase, and start with a letter."
  }
}

variable "attach_aws_managed_ssm_policy" {
  description = "Also attach AmazonSSMManagedInstanceCore. Enable only in real AWS."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to IAM resources that support tags."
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
