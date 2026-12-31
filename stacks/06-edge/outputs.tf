output "site_url" {
  value = "https://${var.site_fqdn}"
}

output "origin_fqdn" {
  description = "Stack 70 points this name at the ALB"
  value       = local.origin_fqdn
}

output "cloudfront_domain" {
  value = aws_cloudfront_distribution.site.domain_name
}

output "cloudfront_arn" {
  value = aws_cloudfront_distribution.site.arn
}

output "web_acl_arn" {
  value = aws_wafv2_web_acl.site.arn
}
