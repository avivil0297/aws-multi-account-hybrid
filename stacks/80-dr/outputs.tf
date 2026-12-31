output "origin_fqdn" {
  value = local.origin_fqdn
}

output "dr_alb_dns_name" {
  value = aws_lb.dr.dns_name
}

output "ecs_cluster" {
  value = aws_ecs_cluster.dr.name
}

output "ecs_service" {
  value = aws_ecs_service.dr.name
}

output "image" {
  value = "${local.registry.dr_repository_url}:${var.dr_image_tag}"
}
