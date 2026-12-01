output "execution_target" {
  description = "Confirms this state belongs to LocalStack."
  value       = var.execution_target
}

output "localstack_endpoint" {
  description = "Endpoint used by the AWS provider."
  value       = var.localstack_endpoint
}

output "placeholder_ami_id" {
  description = "Fictitious AMI registered in LocalStack. It is not a Windows image."
  value       = aws_ami.placeholder.id
}

output "vpc_id" {
  description = "Lab VPC id."
  value       = module.network.vpc_id
}

output "subnet_id" {
  description = "Private subnet id."
  value       = module.network.subnet_id
}

output "domain_controller_security_group_id" {
  description = "Security group for domain controllers."
  value       = module.security.domain_controller_security_group_id
}

output "member_security_group_id" {
  description = "Security group for member servers."
  value       = module.security.member_security_group_id
}

output "instance_profile_name" {
  description = "SSM instance profile."
  value       = module.iam.instance_profile_name
}

output "private_ips" {
  description = "Private addresses of the simulated instances."
  value       = module.compute.private_ips
}

output "public_ips" {
  description = "Public addresses. They remain null."
  value       = module.compute.public_ips
}

output "dc02_deployed" {
  description = "Whether DC02 was created."
  value       = module.compute.dc02_deployed
}

output "dc02_private_ip" {
  description = "Address held for DC02."
  value       = module.compute.dc02_private_ip
}
