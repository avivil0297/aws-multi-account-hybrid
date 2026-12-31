# -----------------------------------------------------------------------------
# Central egress VPC (network 10: "all private networks need internet for patching")
#   Every private spoke sends 0.0.0.0/0 to the TGW; the TGW default route points
#   to this VPC; one NAT gateway per AZ (CISO 6: an AZ failure keeps the other AZ online).
#   Spokes stay without IGWs or public IPs (network 9).
#   Part of stack 10, so `make sleep` destroys it and `make wake` rebuilds it
#   (NAT gateways bill per hour).
#
#   10.100.0.0/26   public-a (NAT GW + IGW route)   10.100.0.64/26  public-b
#   10.100.0.192/28 tgw-a                            10.100.0.208/28 tgw-b
# -----------------------------------------------------------------------------
resource "aws_vpc" "egress" {
  cidr_block           = var.egress_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "lovely-egress-vpc" }
}

resource "aws_internet_gateway" "egress" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "lovely-egress-igw" }
}

resource "aws_subnet" "egress_public" {
  for_each          = local.az_idx
  vpc_id            = aws_vpc.egress.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.egress_vpc_cidr, 2, each.value) # /26
  tags              = { Name = "lovely-egress-public-${substr(each.key, -1, 1)}", Tier = "public" }
}

resource "aws_subnet" "egress_tgw" {
  for_each          = local.az_idx
  vpc_id            = aws_vpc.egress.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.egress_vpc_cidr, 4, 12 + each.value) # /28
  tags              = { Name = "lovely-egress-tgw-${substr(each.key, -1, 1)}", Tier = "tgw" }
}

# ---------------- NAT gateways (one per AZ) ----------------
resource "aws_eip" "nat" {
  for_each   = local.az_idx
  domain     = "vpc"
  tags       = { Name = "lovely-egress-nat-${substr(each.key, -1, 1)}" }
  depends_on = [aws_internet_gateway.egress]
}

resource "aws_nat_gateway" "egress" {
  for_each      = local.az_idx
  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.egress_public[each.key].id
  tags          = { Name = "lovely-egress-nat-${substr(each.key, -1, 1)}" }
}

# ---------------- TGW attachment ----------------
resource "aws_ec2_transit_gateway_vpc_attachment" "egress" {
  transit_gateway_id = aws_ec2_transit_gateway.hub.id
  vpc_id             = aws_vpc.egress.id
  subnet_ids         = [for s in aws_subnet.egress_tgw : s.id]
  dns_support        = "enable"
  tags               = { Name = "lovely-tgwa-egress" }
}

# Default route of the whole hub: anything not known (spokes, Israel site) goes to egress.
# The Israel firewall also learns it over BGP, but its static default (admin distance 10)
# keeps winning over eBGP (20), so the site keeps using its own internet.
resource "aws_ec2_transit_gateway_route" "default_to_egress" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.egress.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway.hub.association_default_route_table_id
}

# ---------------- Route tables inside the egress VPC ----------------
# Public: internet out through the IGW, return traffic to the spokes through the TGW.
resource "aws_route_table" "egress_public" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "lovely-egress-public-rt" }
}

resource "aws_route" "egress_public_internet" {
  route_table_id         = aws_route_table.egress_public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.egress.id
}

resource "aws_route" "egress_public_to_spokes" {
  route_table_id         = aws_route_table.egress_public.id
  destination_cidr_block = "10.0.0.0/8"
  transit_gateway_id     = aws_ec2_transit_gateway.hub.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.egress]
}

resource "aws_route_table_association" "egress_public" {
  for_each       = aws_subnet.egress_public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.egress_public.id
}

# TGW subnets: traffic arriving from the TGW goes to the NAT gateway of the same AZ.
resource "aws_route_table" "egress_tgw" {
  for_each = local.az_idx
  vpc_id   = aws_vpc.egress.id
  tags     = { Name = "lovely-egress-tgw-rt-${substr(each.key, -1, 1)}" }
}

resource "aws_route" "egress_tgw_to_nat" {
  for_each               = local.az_idx
  route_table_id         = aws_route_table.egress_tgw[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.egress[each.key].id
}

resource "aws_route_table_association" "egress_tgw" {
  for_each       = aws_subnet.egress_tgw
  subnet_id      = each.value.id
  route_table_id = aws_route_table.egress_tgw[each.key].id
}

# ---------------- Spokes: default route to the TGW ----------------
resource "aws_route" "private_default" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  transit_gateway_id     = aws_ec2_transit_gateway.hub.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.wordpress]
}

output "egress_vpc_id" {
  value = aws_vpc.egress.id
}

output "nat_public_ips" {
  description = "Source IPs of all private spokes on the internet (useful for allow-lists)"
  value       = [for e in aws_eip.nat : e.public_ip]
}
