output "role_name" {
  description = "Name of the EC2 role used for Session Manager."
  value       = aws_iam_role.ssm.name
}

output "role_arn" {
  description = "ARN of the EC2 role used for Session Manager."
  value       = aws_iam_role.ssm.arn
}

output "instance_profile_name" {
  description = "Instance profile name to associate with lab instances."
  value       = aws_iam_instance_profile.ssm.name
}

output "aws_managed_ssm_policy_attached" {
  description = "Whether AmazonSSMManagedInstanceCore is attached."
  value       = var.attach_aws_managed_ssm_policy
}
