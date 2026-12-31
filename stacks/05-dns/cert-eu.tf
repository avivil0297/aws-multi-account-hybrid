# -----------------------------------------------------------------------------
# Certificate for the DR site's ALB in eu-central-1 (R&D 7). Same names as the us-east-1
# certificate (apex + wildcard). ACM gives the same DNS validation CNAME for the same name
# in the same account, in every region, so the records created for the us-east-1
# certificate (main.tf) validate this one too: no new records. Persistent and free.
# -----------------------------------------------------------------------------
resource "aws_acm_certificate" "rnd_eu" {
  provider                  = aws.eu
  domain_name               = var.zone_name
  subject_alternative_names = ["*.${var.zone_name}"]
  validation_method         = "DNS"
  key_algorithm             = "RSA_2048"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate_validation" "rnd_eu" {
  provider        = aws.eu
  certificate_arn = aws_acm_certificate.rnd_eu.arn
  # the fqdns of the records ACM asks for in eu-central-1 (identical to the us-east-1 ones)
  validation_record_fqdns = [for o in aws_acm_certificate.rnd_eu.domain_validation_options : o.resource_record_name]

  timeouts {
    create = "45m"
  }
}

output "certificate_arn_eu" {
  description = "eu-central-1 certificate for the DR ALB (validated)"
  value       = aws_acm_certificate_validation.rnd_eu.certificate_arn
}
