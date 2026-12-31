output "use1_vpc_id" {
  value = aws_vpc.use1.id
}

output "use1_vpc_cidr" {
  value = aws_vpc.use1.cidr_block
}

output "segment_subnets" {
  description = "The private segment (network 6 for IT): two /24 = 502 usable addresses"
  value       = [for s in aws_subnet.private : s.cidr_block]
}

output "eu_vpc_id" {
  value = aws_vpc.eu.id
}

output "tgw_attachment_id" {
  value = aws_ec2_transit_gateway_vpc_attachment.spoke.id
}

output "test_instance_id" {
  value = try(aws_instance.test[0].id, null)
}

output "test_instance_private_ip" {
  value = try(aws_instance.test[0].private_ip, null)
}

output "private_subnet_ids" {
  value = [for s in aws_subnet.private : s.id]
}

output "eice_sg_id" {
  value = try(aws_security_group.eice[0].id, null)
}

output "s3_endpoint_id" {
  value = aws_vpc_endpoint.s3.id
}

output "key_name" {
  value = aws_key_pair.this.key_name
}

output "golden_ami_id" {
  value = module.golden_ami.id
}
