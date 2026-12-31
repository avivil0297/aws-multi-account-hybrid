# Test instance for the S2S ping test (lab pages 29-30), no public IP, no bastion.
# Access: EC2 Instance Connect Endpoint (free):
#   aws ec2-instance-connect ssh --instance-id <id> --connection-type eice
# Not tagged KeepAlive -> the nightly cleanup Lambda terminates it. Re-apply to recreate.

resource "aws_security_group" "eice" {
  count       = var.enable_test_instance ? 1 : 0
  name        = "lovely-wordpress-eice"
  description = "EC2 Instance Connect Endpoint"
  vpc_id      = aws_vpc.wordpress.id
}

resource "aws_vpc_security_group_egress_rule" "eice_ssh" {
  count             = var.enable_test_instance ? 1 : 0
  security_group_id = aws_security_group.eice[0].id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.wordpress_vpc_cidr
}

resource "aws_ec2_instance_connect_endpoint" "this" {
  count              = var.enable_test_instance ? 1 : 0
  subnet_id          = aws_subnet.private[local.azs[0]].id
  security_group_ids = [aws_security_group.eice[0].id]
  preserve_client_ip = false
  tags               = { Name = "lovely-wordpress-eice" }
}

resource "aws_security_group" "test" {
  count       = var.enable_test_instance ? 1 : 0
  name        = "lovely-wordpress-test"
  description = "S2S test instance: ICMP from Israel site, SSH from EICE"
  vpc_id      = aws_vpc.wordpress.id
}

resource "aws_vpc_security_group_ingress_rule" "test_icmp" {
  for_each          = var.enable_test_instance ? toset(var.onprem_cidrs) : toset([])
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
  key_name               = aws_key_pair.rnd.key_name # CISO 7: the R&D key pair
  subnet_id              = aws_subnet.private[local.azs[0]].id
  vpc_security_group_ids = [aws_security_group.test[0].id]
  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }
  root_block_device {
    encrypted   = true
    volume_type = "gp3"
  }
  tags = { Name = "lovely-wordpress-s2s-test" }
}
