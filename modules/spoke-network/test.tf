# Test VM in the us-east-1 spoke (no public IP, EICE access): proves TGW, egress and VPN reach.
resource "aws_security_group" "eice" {
  provider    = aws.use1
  count       = var.enable_test_instance ? 1 : 0
  name        = "lovely-${var.name}-eice"
  description = "EC2 Instance Connect Endpoint"
  vpc_id      = aws_vpc.use1.id
}

resource "aws_vpc_security_group_egress_rule" "eice_ssh" {
  provider          = aws.use1
  count             = var.enable_test_instance ? 1 : 0
  security_group_id = aws_security_group.eice[0].id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.use1_cidr
}

resource "aws_ec2_instance_connect_endpoint" "this" {
  provider           = aws.use1
  count              = var.enable_test_instance ? 1 : 0
  subnet_id          = aws_subnet.private[keys(local.use1_azs)[0]].id
  security_group_ids = [aws_security_group.eice[0].id]
  preserve_client_ip = false
  tags               = { Name = "lovely-${var.name}-eice" }
}

resource "aws_security_group" "test" {
  provider    = aws.use1
  count       = var.enable_test_instance ? 1 : 0
  name        = "lovely-${var.name}-test"
  description = "Spoke test VM: ICMP from AWS and the Israel site, SSH from EICE"
  vpc_id      = aws_vpc.use1.id
}

resource "aws_vpc_security_group_ingress_rule" "test_icmp" {
  provider          = aws.use1
  for_each          = var.enable_test_instance ? toset(concat(["10.0.0.0/8"], var.onprem_cidrs)) : toset([])
  security_group_id = aws_security_group.test[0].id
  ip_protocol       = "icmp"
  from_port         = -1
  to_port           = -1
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_ingress_rule" "test_ssh" {
  provider                     = aws.use1
  count                        = var.enable_test_instance ? 1 : 0
  security_group_id            = aws_security_group.test[0].id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.eice[0].id
}

resource "aws_vpc_security_group_egress_rule" "test_all" {
  provider          = aws.use1
  count             = var.enable_test_instance ? 1 : 0
  security_group_id = aws_security_group.test[0].id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "test" {
  provider               = aws.use1
  count                  = var.enable_test_instance ? 1 : 0
  ami                    = var.test_ami_id != "" ? var.test_ami_id : module.golden_ami.id # CISO 11
  instance_type          = var.test_instance_type
  key_name               = aws_key_pair.this.key_name # CISO 7
  subnet_id              = aws_subnet.private[keys(local.use1_azs)[0]].id
  vpc_security_group_ids = [aws_security_group.test[0].id]
  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }
  root_block_device {
    encrypted   = true
    volume_type = "gp3"
  }
  tags = { Name = "lovely-${var.name}-test" }
}
