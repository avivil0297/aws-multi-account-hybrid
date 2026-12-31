output "tgw_id" {
  value = aws_ec2_transit_gateway.hub.id
}

output "tgw_asn" {
  value = aws_ec2_transit_gateway.hub.amazon_side_asn
}

output "tgw_default_route_table_id" {
  value = aws_ec2_transit_gateway.hub.association_default_route_table_id
}

output "wordpress_vpc_id" {
  value = aws_vpc.wordpress.id
}

output "wordpress_vpc_cidr" {
  value = aws_vpc.wordpress.cidr_block
}

output "test_instance_id" {
  value = try(aws_instance.test[0].id, null)
}

output "test_instance_private_ip" {
  value = try(aws_instance.test[0].private_ip, null)
}

output "tgw_ram_share_arn" {
  value = aws_ram_resource_share.tgw.arn
}

output "private_subnet_ids" {
  description = "WordPress / R&D private subnets (one per AZ), for RDS, EFS and the ASG"
  value       = [for s in aws_subnet.private : s.id]
}

output "private_route_table_id" {
  value = aws_route_table.private.id
}

output "azs" {
  value = local.azs
}

output "eice_sg_id" {
  description = "EC2 Instance Connect Endpoint SG in the WordPress VPC (SSH source for private servers)"
  value       = try(aws_security_group.eice[0].id, null)
}
