output "account_id" {
  description = "Account that passed the lab guard."
  value       = data.aws_caller_identity.current.account_id
}

output "region" {
  description = "Region selected for this lab."
  value       = var.region
}

output "ami_id" {
  description = "Windows Server 2022 AMI resolved for the instances."
  value       = local.ami_id
}

output "vpc_id" {
  description = "Lab VPC id."
  value       = module.network.vpc_id
}

output "subnet_id" {
  description = "Private subnet id."
  value       = module.network.subnet_id
}

output "private_ips" {
  description = "Private addresses of the lab instances."
  value       = module.compute.private_ips
}

output "public_ips" {
  description = "Public addresses. They remain null."
  value       = module.compute.public_ips
}

output "root_volume_encrypted" {
  description = "Root volume encryption flags."
  value       = module.compute.root_volume_encrypted
}

output "dc02_deployed" {
  description = "Whether DC02 was created."
  value       = module.compute.dc02_deployed
}

output "instance_profile_name" {
  description = "SSM instance profile."
  value       = module.iam.instance_profile_name
}
