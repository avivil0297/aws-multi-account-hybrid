output "vpc_cidr" {
  value = aws_vpc.israel.cidr_block
}

output "pan_instance_id" {
  value = aws_instance.pan.id
}

output "pan_mgmt_public_ip" {
  value = aws_eip.mgmt.public_ip
}

output "pan_untrust_public_ip" {
  description = "Customer Gateway IP for the S2S VPN"
  value       = aws_eip.untrust.public_ip
}

# Interface addresses in PAN-OS notation (ip/prefix)
output "pan_untrust_if_cidr" {
  value = "${local.untrust_ip}/${split("/", local.untrust_cidr)[1]}"
}

output "pan_trust_if_cidr" {
  value = "${local.trust_ip}/${split("/", local.trust_cidr)[1]}"
}

output "untrust_gateway" {
  description = "VPC router of the untrust subnet (next hop for 0.0.0.0/0 on ethernet1/1)"
  value       = cidrhost(local.untrust_cidr, 1)
}

output "trust_gateway" {
  description = "VPC router of the trust subnet (next hop for the site CIDR on ethernet1/2)"
  value       = cidrhost(local.trust_cidr, 1)
}

output "untrust_sg_id" {
  value = aws_security_group.untrust.id
}

output "pan_admin_secret_name" {
  value = aws_secretsmanager_secret.pan_admin.name
}

output "pan_api_key_secret_name" {
  value = aws_secretsmanager_secret.pan_api_key.name
}

output "pan_auth_code_secret_name" {
  value = aws_secretsmanager_secret.pan_auth_code.name
}

output "test_instance_id" {
  value = try(aws_instance.test[0].id, null)
}

output "test_instance_private_ip" {
  value = try(aws_instance.test[0].private_ip, null)
}

output "pan_license_mode" {
  value = var.pan_license_mode
}
