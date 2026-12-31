# -----------------------------------------------------------------------------
# CISO 10: private names for the data tier in lovely.internal (zone from stack 10).
# Operators and the other VPCs use these names; the app itself keeps the AWS endpoint names,
# because TLS to Aurora is verified against the certificate name (*.rds.amazonaws.com) and a
# CNAME would fail that check. Both are FQDNs, never IPs.
# -----------------------------------------------------------------------------
locals {
  internal_zone_id = try(local.hub.internal_zone_id, null)
  internal_names = local.internal_zone_id == null ? {} : {
    "db.rnd.lovely.internal"    = aws_rds_cluster.site.endpoint
    "db-ro.rnd.lovely.internal" = aws_rds_cluster.site.reader_endpoint
    "files.rnd.lovely.internal" = aws_efs_file_system.site.dns_name
  }
}

resource "aws_route53_record" "internal" {
  for_each = local.internal_names
  zone_id  = local.internal_zone_id
  name     = each.key
  type     = "CNAME"
  ttl      = 60
  records  = [each.value]
}
