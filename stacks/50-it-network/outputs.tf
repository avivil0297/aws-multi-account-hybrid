output "use1_vpc_cidr" {
  value = module.network.use1_vpc_cidr
}

output "segment_subnets" {
  value = module.network.segment_subnets
}

output "eu_vpc_id" {
  value = module.network.eu_vpc_id
}

output "tgw_attachment_id" {
  value = module.network.tgw_attachment_id
}

output "test_instance_id" {
  value = module.network.test_instance_id
}

output "test_instance_private_ip" {
  value = module.network.test_instance_private_ip
}

output "private_subnet_ids" {
  value = module.network.private_subnet_ids
}
