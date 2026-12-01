output "instance_ids" {
  description = "Instance ids keyed by lab name."
  value       = { for key, inst in aws_instance.this : key => inst.id }
}

output "private_ips" {
  description = "Private IPv4 addresses keyed by lab name."
  value       = { for key, eni in aws_network_interface.primary : key => one(eni.private_ips) }
}

output "public_ips" {
  description = "Public IPv4 addresses keyed by lab name. Values stay null."
  value       = { for key, inst in aws_instance.this : key => inst.public_ip }
}

output "associate_public_ip" {
  description = "Public IP association flag keyed by lab name. A pre-created interface cannot request one."
  value       = { for key, _ in aws_network_interface.primary : key => false }
}

output "root_volume_encrypted" {
  description = "Root volume encryption flag keyed by lab name."
  value       = { for key, inst in aws_instance.this : key => inst.root_block_device[0].encrypted }
}

output "computer_names" {
  description = "Windows computer names recorded as tags."
  value       = { for key, inst in aws_instance.this : key => inst.tags["ComputerName"] }
}

output "dc02_deployed" {
  description = "Whether the DC02 instance is included in this configuration."
  value       = var.enable_dc02
}

output "dc02_private_ip" {
  description = "Address reserved or assigned for DC02."
  value       = var.dc02_private_ip
}

output "dc02_reservation_network_interface_id" {
  description = "Unattached network interface that holds the DC02 address, when reserved."
  value       = try(aws_network_interface.dc02_reservation[0].id, null)
}
