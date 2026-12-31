# -----------------------------------------------------------------------------
# CISO 7: this OU's own key pair (lovely-it / lovely-devops) in the spoke account.
# CISO 11: the golden AMI from IT.
# CISO 10: the spoke VPC joins the private zone lovely.internal (owned by R&D): R&D
# authorizes the association, the spoke account makes it; plus a name for the test VM.
# -----------------------------------------------------------------------------
resource "aws_key_pair" "this" {
  provider   = aws.use1
  key_name   = "lovely-${var.name}"
  public_key = var.ssh_public_key
}

module "golden_ami" {
  source    = "../golden-ami"
  providers = { aws = aws.use1 }
}

resource "aws_route53_vpc_association_authorization" "internal" {
  provider = aws.hub
  count    = var.internal_zone_id == null ? 0 : 1
  zone_id  = var.internal_zone_id
  vpc_id   = aws_vpc.use1.id
}

resource "aws_route53_zone_association" "internal" {
  provider = aws.use1
  count    = var.internal_zone_id == null ? 0 : 1
  zone_id  = aws_route53_vpc_association_authorization.internal[0].zone_id
  vpc_id   = aws_route53_vpc_association_authorization.internal[0].vpc_id
}

resource "aws_route53_record" "test" {
  provider = aws.hub
  count    = var.internal_zone_id != null && var.enable_test_instance ? 1 : 0
  zone_id  = var.internal_zone_id
  name     = "test.${var.name}.lovely.internal"
  type     = "A"
  ttl      = 60
  records  = [aws_instance.test[0].private_ip]
}
