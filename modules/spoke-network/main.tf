# -----------------------------------------------------------------------------
# Spoke account network (IT, DevOps): networks 3, 4 and 6.
#   us-east-1: VPC /22 = private /24 x2 (the /23 segment) + TGW /28 x2, attached to the
#              shared hub TGW (attachment created here, accepted in R&D with aws.hub).
#              Private 0.0.0.0/0 -> TGW -> central egress VPC (network 10).
#   eu-central-1: VPC with two private subnets (network 4). No workloads, no egress yet.
# -----------------------------------------------------------------------------
data "aws_availability_zones" "use1" {
  provider = aws.use1
  state    = "available"
}

data "aws_availability_zones" "eu" {
  provider = aws.eu
  state    = "available"
}

locals {
  use1_azs = { for i, az in slice(data.aws_availability_zones.use1.names, 0, 2) : az => i }
  eu_azs   = { for i, az in slice(data.aws_availability_zones.eu.names, 0, 2) : az => i }
  tgw_blk  = cidrsubnet(var.use1_cidr, 2, 3) # last /24 of the /22
}

# ---------------- us-east-1 spoke ----------------
resource "aws_vpc" "use1" {
  provider             = aws.use1
  cidr_block           = var.use1_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "lovely-${var.name}-vpc-use1" }
}

resource "aws_subnet" "private" {
  provider          = aws.use1
  for_each          = local.use1_azs
  vpc_id            = aws_vpc.use1.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.use1_cidr, 2, each.value) # /24
  tags              = { Name = "lovely-${var.name}-private-${substr(each.key, -1, 1)}", Tier = "private" }
}

resource "aws_subnet" "tgw" {
  provider          = aws.use1
  for_each          = local.use1_azs
  vpc_id            = aws_vpc.use1.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(local.tgw_blk, 4, each.value) # /28
  tags              = { Name = "lovely-${var.name}-tgw-${substr(each.key, -1, 1)}", Tier = "tgw" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "spoke" {
  provider           = aws.use1
  transit_gateway_id = var.tgw_id
  vpc_id             = aws_vpc.use1.id
  subnet_ids         = [for s in aws_subnet.tgw : s.id]
  dns_support        = "enable"
  tags               = { Name = "lovely-tgwa-${var.name}" }
}

# Accepted in the network account: R&D stays in control of what joins the hub.
resource "aws_ec2_transit_gateway_vpc_attachment_accepter" "spoke" {
  provider                                        = aws.hub
  transit_gateway_attachment_id                   = aws_ec2_transit_gateway_vpc_attachment.spoke.id
  transit_gateway_default_route_table_association = true
  transit_gateway_default_route_table_propagation = true
  tags                                            = { Name = "lovely-tgwa-${var.name}" }
}

resource "aws_route_table" "private" {
  provider = aws.use1
  vpc_id   = aws_vpc.use1.id
  tags     = { Name = "lovely-${var.name}-private-rt" }
}

resource "aws_route" "private_default" {
  provider               = aws.use1
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  transit_gateway_id     = var.tgw_id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment_accepter.spoke]
}

resource "aws_route_table_association" "private" {
  provider       = aws.use1
  for_each       = aws_subnet.private
  subnet_id      = each.value.id
  route_table_id = aws_route_table.private.id
}

# ---------------- eu-central-1 VPC (network 4) ----------------
resource "aws_vpc" "eu" {
  provider             = aws.eu
  cidr_block           = var.eu_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "lovely-${var.name}-vpc-euc1" }
}

resource "aws_subnet" "eu_private" {
  provider          = aws.eu
  for_each          = local.eu_azs
  vpc_id            = aws_vpc.eu.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.eu_cidr, 1, each.value)
  tags              = { Name = "lovely-${var.name}-euc1-private-${substr(each.key, -1, 1)}", Tier = "private" }
}

# ---------------- S3 gateway endpoint (free) ----------------
# S3 traffic from the private subnets stays on the AWS network (no NAT data charge) and gives
# requests an aws:SourceVpc / aws:SourceVpce, which IAM and bucket policies can require
# (CISO 8, resource sharing 8: the IT admin EC2 reaches the Lovely bucket only this way).
data "aws_region" "use1" {
  provider = aws.use1
}

resource "aws_vpc_endpoint" "s3" {
  provider          = aws.use1
  vpc_id            = aws_vpc.use1.id
  service_name      = "com.amazonaws.${data.aws_region.use1.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]
  tags              = { Name = "lovely-${var.name}-s3-gateway" }
}
