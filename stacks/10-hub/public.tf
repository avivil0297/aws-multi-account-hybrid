# -----------------------------------------------------------------------------
# Public edge of the WordPress VPC (network 2: public + private): an IGW and two public
# subnets in the reserved 10.10.4.0/23, used ONLY by the internet-facing ALB (stack 70).
# The ALB accepts traffic only from CloudFront. Servers, RDS and EFS stay private, and the
# private subnets keep sending 0.0.0.0/0 to the TGW (central egress).
#   10.10.4.0/24 public-a      10.10.5.0/24 public-b
# -----------------------------------------------------------------------------
resource "aws_internet_gateway" "wordpress" {
  vpc_id = aws_vpc.wordpress.id
  tags   = { Name = "lovely-wordpress-igw" }
}

resource "aws_subnet" "public" {
  for_each          = local.az_idx
  vpc_id            = aws_vpc.wordpress.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(cidrsubnet(var.wordpress_vpc_cidr, 2, 2), 1, each.value) # /24 in 10.10.4.0/23
  tags              = { Name = "lovely-wordpress-public-${substr(each.key, -1, 1)}", Tier = "public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.wordpress.id
  tags   = { Name = "lovely-wordpress-public-rt" }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.wordpress.id
}

resource "aws_route_table_association" "public" {
  for_each       = aws_subnet.public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

output "public_subnet_ids" {
  description = "Public subnets of the WordPress VPC (ALB only)"
  value       = [for s in aws_subnet.public : s.id]
}
