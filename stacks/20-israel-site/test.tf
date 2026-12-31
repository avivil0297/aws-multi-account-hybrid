# Israel-site workload instance (lab: "private instance in California").
# Default route -> PAN trust ENI, so it tests both internet NAT and the VPN.

resource "aws_security_group" "eice" {
  count       = 1 # always on: it is also the only way into the PAN management interface (mgmt-access.tf)
  name        = "lovely-israel-eice"
  description = "EC2 Instance Connect Endpoint"
  vpc_id      = aws_vpc.israel.id
}

resource "aws_vpc_security_group_egress_rule" "eice_ssh" {
  count             = var.enable_test_instance ? 1 : 0
  security_group_id = aws_security_group.eice[0].id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = local.workload_cidr
}

resource "aws_ec2_instance_connect_endpoint" "this" {
  count              = 1 # always on (free): PAN management access goes through it
  subnet_id          = aws_subnet.workload.id
  security_group_ids = [aws_security_group.eice[0].id]
  preserve_client_ip = false
  tags               = { Name = "lovely-israel-eice" }
}

resource "aws_security_group" "test" {
  count       = var.enable_test_instance ? 1 : 0
  name        = "lovely-israel-test"
  description = "S2S test instance: ICMP from AWS, SSH from EICE"
  vpc_id      = aws_vpc.israel.id
}

resource "aws_vpc_security_group_ingress_rule" "test_icmp" {
  for_each          = var.enable_test_instance ? toset(var.aws_cidrs) : toset([])
  security_group_id = aws_security_group.test[0].id
  ip_protocol       = "icmp"
  from_port         = -1
  to_port           = -1
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_ingress_rule" "test_ssh" {
  count                        = var.enable_test_instance ? 1 : 0
  security_group_id            = aws_security_group.test[0].id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.eice[0].id
}

resource "aws_vpc_security_group_egress_rule" "test_all" {
  count             = var.enable_test_instance ? 1 : 0
  security_group_id = aws_security_group.test[0].id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "test" {
  count                  = var.enable_test_instance ? 1 : 0
  ami                    = var.test_ami_id != "" ? var.test_ami_id : module.golden_ami.id # CISO 11
  instance_type          = var.test_instance_type
  key_name               = aws_key_pair.pan.key_name # CISO 7: the Israel site's R&D key (lovely-pan)
  subnet_id              = aws_subnet.workload.id
  private_ip             = cidrhost(local.workload_cidr, 80)
  vpc_security_group_ids = [aws_security_group.test[0].id]
  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }
  root_block_device {
    encrypted   = true
    volume_type = "gp3"
  }
  tags = { Name = "lovely-israel-s2s-test" }
}

module "golden_ami" {
  source = "../../modules/golden-ami" # eu-central-1 copy of IT's golden AMI
}
