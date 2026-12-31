# -----------------------------------------------------------------------------
# 80-dr (R&D account, eu-central-1): the DR site, R&D 7 ("if the AWS region fails, deploy
# at least a static web site or equivalent of the same web application on a different
# region"). Primary on EC2, DR in containers.
#
#   Route 53 failover on origin.rnd.example.com (the name CloudFront uses):
#   PRIMARY = us-east-1 ALB (stack 70), SECONDARY = the ALB of THIS stack. When the primary
#   ALB has no healthy target (or stack 70 is gone), Route 53 answers with this ALB.
#   (CloudFront origin failover would be faster but is not allowed on the FREE plan.)
#
#   Option A (team decision 2026-12-13): the same static site in "backup mode": the game
#   runs, cloud saves and the leaderboard are off (/api/* -> 503, app.js shows a banner).
#   No database copy on purpose: an Aurora Global Database cannot use the RDS-managed
#   password (R&D 9/10). Upgrade path B: Global Database + EFS replication.
#
#   CISO 9: ECS on FARGATE, no servers to manage. CISO 8: tasks in private subnets with
#   no internet route; ECR, S3 and CloudWatch Logs only through VPC endpoints.
#   CISO 5: HTTPS on every hop (CloudFront -> ALB -> task :8443). Destroyed by make down.
# -----------------------------------------------------------------------------
data "terraform_remote_state" "dns" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/05-dns.tfstate"
    region = "us-east-1"
  }
}

data "terraform_remote_state" "registry" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/07-registry.tfstate"
    region = "us-east-1"
  }
}

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_caller_identity" "current" {}

locals {
  dns           = data.terraform_remote_state.dns.outputs
  registry      = data.terraform_remote_state.registry.outputs
  azs           = slice(data.aws_availability_zones.available.names, 0, 2)
  origin_fqdn   = "origin.${local.dns.zone_name}"                                                       # same name as the primary (stack 70)
  exec_role_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/lovely-dr-ecs-exec" # bootstrap/dr-iam.tf
}

# ---------------- network ----------------
resource "aws_vpc" "dr" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # required for the interface endpoints' private DNS
  tags                 = { Name = "lovely-dr" }
}

resource "aws_internet_gateway" "dr" {
  vpc_id = aws_vpc.dr.id
  tags   = { Name = "lovely-dr" }
}

# /26 each: public (ALB) .0 and .64, private (tasks + endpoints) .128 and .192
resource "aws_subnet" "public" {
  count             = 2
  vpc_id            = aws_vpc.dr.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 2, count.index)
  availability_zone = local.azs[count.index]
  tags              = { Name = "lovely-dr-public-${local.azs[count.index]}" }
}

resource "aws_subnet" "private" {
  count             = 2
  vpc_id            = aws_vpc.dr.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 2, count.index + 2)
  availability_zone = local.azs[count.index]
  tags              = { Name = "lovely-dr-private-${local.azs[count.index]}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.dr.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.dr.id
  }
  tags = { Name = "lovely-dr-public" }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# Private: NO default route at all. The tasks reach only what the endpoints offer.
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.dr.id
  tags   = { Name = "lovely-dr-private" }
}

resource "aws_route_table_association" "private" {
  count          = 2
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

# ---------------- VPC endpoints (CISO 8) ----------------
resource "aws_security_group" "endpoints" {
  name        = "lovely-dr-endpoints"
  description = "Interface endpoints: HTTPS from inside the DR VPC only"
  vpc_id      = aws_vpc.dr.id
  tags        = { Name = "lovely-dr-endpoints" }
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_https" {
  security_group_id = aws_security_group.endpoints.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.vpc_cidr
}

# ecr.api = registry API (auth, manifests), ecr.dkr = docker pulls, logs = awslogs driver
resource "aws_vpc_endpoint" "interface" {
  for_each            = toset(["ecr.api", "ecr.dkr", "logs"])
  vpc_id              = aws_vpc.dr.id
  service_name        = "com.amazonaws.eu-central-1.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = aws_subnet.private[*].id
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true
  tags                = { Name = "lovely-dr-${each.key}" }
}

# ECR stores the image layers in S3: a (free) gateway endpoint on the private route table
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.dr.id
  service_name      = "com.amazonaws.eu-central-1.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]
  tags              = { Name = "lovely-dr-s3" }
}
