output "zone_id" {
  value = aws_route53_zone.rnd.zone_id
}

output "zone_name" {
  value = aws_route53_zone.rnd.name
}

output "name_servers" {
  description = "Put these 4 values in an NS record named rnd in the example.com zone (management account)"
  value       = aws_route53_zone.rnd.name_servers
}

output "certificate_arn" {
  description = "Use only after delegation_done = true has been applied (validated)"
  value       = aws_acm_certificate.rnd.arn
}

output "certificate_validated" {
  value = var.delegation_done
}
