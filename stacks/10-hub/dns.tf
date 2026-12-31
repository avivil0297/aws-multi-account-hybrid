# -----------------------------------------------------------------------------
# CISO 10: everything is reached by name. Public names live under rnd.example.com
# (stack 05-dns); internal assets get names in the private zone lovely.internal:
#   test.rnd.lovely.internal       this stack's test VM
#   db / db-ro / files.rnd...      Aurora writer, reader, EFS (stack 70)
#   test.it / test.devops ...      spoke test VMs (modules/spoke-network)
#   bucket-admin.it.lovely.internal  the IT admin EC2 (stack 50)
# The zone lives in R&D (the network account) and is associated with the IT and DevOps
# VPCs cross-account (authorization here, association by the spoke stacks).
# Rebuilt daily with the hub: a zone deleted within 12 hours of creation is not billed.
# force_destroy: the spoke stacks are destroyed first, this is only a safety net.
# -----------------------------------------------------------------------------
resource "aws_route53_zone" "internal" {
  name          = "lovely.internal"
  comment       = "Lovely private names (CISO 10)"
  force_destroy = true
  vpc {
    vpc_id = aws_vpc.wordpress.id
  }
  lifecycle {
    ignore_changes = [vpc] # the IT / DevOps VPCs are added by aws_route53_zone_association
  }
}

resource "aws_route53_record" "test" {
  count   = var.enable_test_instance ? 1 : 0
  zone_id = aws_route53_zone.internal.zone_id
  name    = "test.rnd.lovely.internal"
  type    = "A"
  ttl     = 60
  records = [aws_instance.test[0].private_ip]
}

output "internal_zone_id" {
  value = aws_route53_zone.internal.zone_id
}

output "internal_zone_name" {
  value = aws_route53_zone.internal.name
}
