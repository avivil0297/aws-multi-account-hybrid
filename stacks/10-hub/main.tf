# -----------------------------------------------------------------------------
# 10-hub (R&D account, us-east-1)
#   Transit Gateway = the hub of the Lovely network.
#   WordPress VPC 10.10.0.0/21 = first spoke (private + TGW subnets only).
#   Central egress VPC (egress.tf) = internet for all private subnets (network 10).
#   Replaces the lab's "Frankfurt VPC + Virtual Private Gateway":
#   we terminate the S2S VPN on the TGW, so every spoke reaches the Israel site.
# -----------------------------------------------------------------------------
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs    = slice(data.aws_availability_zones.available.names, 0, 2)
  az_idx = { for i, az in local.azs : az => i }

  # WordPress / R&D test VPC /21 subnet plan (network 5: up to 1,000 instances)
  #   10.10.0.0/23  private-a (507 usable)   10.10.2.0/23  private-b (507 usable)  = 1,014
  #   10.10.4.0/23  reserved: public (ALB) - WordPress section
  #   10.10.6.0/28  tgw-a                    10.10.6.16/28 tgw-b
  tgw_block = cidrsubnet(var.wordpress_vpc_cidr, 2, 3)
}

# ---------------- Transit Gateway ----------------
resource "aws_ec2_transit_gateway" "hub" {
  description                     = "Lovely hub TGW (R&D network account)"
  amazon_side_asn                 = var.tgw_asn
  default_route_table_association = "enable" # phase 1: single routing domain
  default_route_table_propagation = "enable" # phase 2: segment with custom TGW route tables
  auto_accept_shared_attachments  = "disable"
  dns_support                     = "enable"
  vpn_ecmp_support                = "enable" # both IPsec tunnels active/active
  tags                            = { Name = "lovely-tgw-use1" }
}

# ---------------- WordPress spoke VPC ----------------
resource "aws_vpc" "wordpress" {
  cidr_block           = var.wordpress_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "lovely-wordpress-vpc" }
}

resource "aws_subnet" "private" {
  for_each          = local.az_idx
  vpc_id            = aws_vpc.wordpress.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.wordpress_vpc_cidr, 2, each.value)
  tags              = { Name = "lovely-wordpress-private-${substr(each.key, -1, 1)}", Tier = "private" }
}

resource "aws_subnet" "tgw" {
  for_each          = local.az_idx
  vpc_id            = aws_vpc.wordpress.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(local.tgw_block, 5, each.value) # /28
  tags              = { Name = "lovely-wordpress-tgw-${substr(each.key, -1, 1)}", Tier = "tgw" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "wordpress" {
  transit_gateway_id = aws_ec2_transit_gateway.hub.id
  vpc_id             = aws_vpc.wordpress.id
  subnet_ids         = [for s in aws_subnet.tgw : s.id]
  dns_support        = "enable"
  tags               = { Name = "lovely-tgwa-wordpress" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.wordpress.id
  tags   = { Name = "lovely-wordpress-private-rt" }
}

resource "aws_route" "private_to_onprem" {
  for_each               = toset(var.onprem_cidrs)
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = each.value
  transit_gateway_id     = aws_ec2_transit_gateway.hub.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.wordpress]
}

resource "aws_route_table_association" "private" {
  for_each       = aws_subnet.private
  subnet_id      = each.value.id
  route_table_id = aws_route_table.private.id
}
