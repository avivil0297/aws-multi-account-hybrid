# -----------------------------------------------------------------------------
# VPC endpoints of the site VPC (CISO 8: private subnets reach AWS services privately).
#   S3 gateway endpoint: free, no ENI, just a route in the private route table. The site
#   servers download the app from the artifact bucket (stack 70) without leaving AWS, and
#   the artifact bucket policy only accepts reads that come through this endpoint.
#   Default (full access) endpoint policy on purpose: the AL2023 package repositories are
#   S3 buckets too, so dnf keeps working. Hardening later: allow only our buckets + the
#   al2023-repos-* buckets.
# -----------------------------------------------------------------------------
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.wordpress.id
  service_name      = "com.amazonaws.us-east-1.s3" # provider region (versions.tf)
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]
  tags              = { Name = "lovely-site-s3" }
}

output "s3_endpoint_id" {
  description = "S3 gateway endpoint of the site VPC (aws:SourceVpce in bucket policies)"
  value       = aws_vpc_endpoint.s3.id
}

# -----------------------------------------------------------------------------
# CISO 8: Secrets Manager interface endpoint. The web servers read the DB secret through
# it (private DNS: the normal secretsmanager.us-east-1.amazonaws.com name resolves to these
# ENIs inside the VPC), not through the NAT. The web role (bootstrap/wordpress-iam.tf) denies
# Secrets Manager calls that do not come through an endpoint of the instance's own VPC.
# Cost: ~$0.01/h per AZ while awake; destroyed by make sleep / down with the rest of stack 10.
# -----------------------------------------------------------------------------
resource "aws_security_group" "endpoints" {
  name        = "lovely-site-endpoints"
  description = "Interface endpoints: HTTPS from the site VPC only"
  vpc_id      = aws_vpc.wordpress.id
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_https" {
  security_group_id = aws_security_group.endpoints.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.wordpress_vpc_cidr
}

resource "aws_vpc_endpoint" "secretsmanager" {
  vpc_id              = aws_vpc.wordpress.id
  service_name        = "com.amazonaws.us-east-1.secretsmanager"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = [for s in aws_subnet.private : s.id] # one ENI per AZ (CISO 6)
  security_group_ids  = [aws_security_group.endpoints.id]
  tags                = { Name = "lovely-site-secretsmanager" }
}

output "secretsmanager_endpoint_id" {
  value = aws_vpc_endpoint.secretsmanager.id
}
