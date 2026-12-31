# -----------------------------------------------------------------------------
# 05-dns (R&D account): PERSISTENT, like bootstrap. Not part of make down / sleep:
#   - a new hosted zone gets new name servers (the parent delegation would break)
#   - every hosted zone kept > 12 h is billed for the month ($0.50)
#   - ACM would have to re-validate
#
# rnd.example.com is delegated ONCE from the parent zone example.com
# (management account) with an NS record; from then on R&D manages its own names
# as code (CISO 10: services by FQDN).
#
# Two applies:
#   1. delegation_done = false: zone + certificate request + validation records.
#      Copy output name_servers into the parent zone (NS record) in management.
#   2. delegation_done = true: wait until ACM has validated the certificate.
# -----------------------------------------------------------------------------
resource "aws_route53_zone" "rnd" {
  name    = var.zone_name
  comment = "Lovely R&D public zone, delegated from example.com (management)"

  lifecycle {
    prevent_destroy = true
  }
}

# One public certificate for the site (CloudFront + ALB): the zone apex and any single label under it.
resource "aws_acm_certificate" "rnd" {
  domain_name               = var.zone_name
  subject_alternative_names = ["*.${var.zone_name}"]
  validation_method         = "DNS"
  key_algorithm             = "RSA_2048"

  lifecycle {
    create_before_destroy = true
  }
}

# Keyed by domain name (known at plan time). The apex and the wildcard share one validation
# record, hence allow_overwrite.
resource "aws_route53_record" "acm_validation" {
  for_each = {
    for o in aws_acm_certificate.rnd.domain_validation_options : o.domain_name => {
      name   = o.resource_record_name
      type   = o.resource_record_type
      record = o.resource_record_value
    }
  }
  zone_id         = aws_route53_zone.rnd.zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 300
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "rnd" {
  count                   = var.delegation_done ? 1 : 0
  certificate_arn         = aws_acm_certificate.rnd.arn
  validation_record_fqdns = [for r in aws_route53_record.acm_validation : r.fqdn]

  timeouts {
    create = "45m"
  }
}
