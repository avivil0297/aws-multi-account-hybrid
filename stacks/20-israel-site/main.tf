# -----------------------------------------------------------------------------
# 20-israel-site (R&D account, eu-central-1)
#   Simulated on-prem "Israel site": own VPC + Palo Alto VM-Series.
#   NOT attached to the TGW - it reaches AWS only through IPsec over the internet,
#   exactly like a real branch. Mirrors the lab's "California VPC" (pages 2-15).
#
#   Design choice: ENIs + EIPs are separate resources. If the firewall instance
#   is replaced (AMI upgrade, rebuild), the EIP stays -> Customer Gateway and
#   VPN (stack 30) are untouched.
# -----------------------------------------------------------------------------
locals {
  mgmt_cidr     = cidrsubnet(var.vpc_cidr, 8, 1)  # 172.16.1.0/24  (lab: 10.0.10.0/24 shared)
  untrust_cidr  = cidrsubnet(var.vpc_cidr, 8, 10) # 172.16.10.0/24 (lab: 10.0.10.0/24)
  trust_cidr    = cidrsubnet(var.vpc_cidr, 8, 30) # 172.16.30.0/24 (lab: 10.0.30.0/24)
  workload_cidr = cidrsubnet(var.vpc_cidr, 8, 40) # 172.16.40.0/24 (lab: 10.0.40.0/24)

  mgmt_ip    = cidrhost(local.mgmt_cidr, 10)
  untrust_ip = cidrhost(local.untrust_cidr, 10)
  trust_ip   = cidrhost(local.trust_cidr, 10)
}

resource "aws_vpc" "israel" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "lovely-israel-site-vpc" }
}

resource "aws_internet_gateway" "israel" {
  vpc_id = aws_vpc.israel.id
  tags   = { Name = "lovely-israel-igw" }
}

resource "aws_subnet" "mgmt" {
  vpc_id            = aws_vpc.israel.id
  availability_zone = var.az
  cidr_block        = local.mgmt_cidr
  tags              = { Name = "lovely-israel-mgmt" }
}

resource "aws_subnet" "untrust" {
  vpc_id            = aws_vpc.israel.id
  availability_zone = var.az
  cidr_block        = local.untrust_cidr
  tags              = { Name = "lovely-israel-untrust" }
}

resource "aws_subnet" "trust" {
  vpc_id            = aws_vpc.israel.id
  availability_zone = var.az
  cidr_block        = local.trust_cidr
  tags              = { Name = "lovely-israel-trust" }
}

resource "aws_subnet" "workload" {
  vpc_id            = aws_vpc.israel.id
  availability_zone = var.az
  cidr_block        = local.workload_cidr
  tags              = { Name = "lovely-israel-workload" }
}

# ---------------- Route tables ----------------
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.israel.id
  tags   = { Name = "lovely-israel-public-rt" }
}

resource "aws_route" "public_default" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.israel.id
}

resource "aws_route_table_association" "mgmt" {
  subnet_id      = aws_subnet.mgmt.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "untrust" {
  subnet_id      = aws_subnet.untrust.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "trust" {
  vpc_id = aws_vpc.israel.id
  tags   = { Name = "lovely-israel-trust-rt" } # local only
}

resource "aws_route_table_association" "trust" {
  subnet_id      = aws_subnet.trust.id
  route_table_id = aws_route_table.trust.id
}

# Workloads send everything (internet + AWS over VPN) to the firewall trust ENI.
resource "aws_route_table" "workload" {
  vpc_id = aws_vpc.israel.id
  tags   = { Name = "lovely-israel-workload-rt" }
}

resource "aws_route" "workload_default" {
  route_table_id         = aws_route_table.workload.id
  destination_cidr_block = "0.0.0.0/0"
  network_interface_id   = aws_network_interface.trust.id
}

resource "aws_route_table_association" "workload" {
  subnet_id      = aws_subnet.workload.id
  route_table_id = aws_route_table.workload.id
}

# ---------------- Security groups (firewall ENIs) ----------------
resource "aws_security_group" "mgmt" {
  name        = "lovely-pan-mgmt"
  description = "PAN management: HTTPS/SSH from admin CIDRs only"
  vpc_id      = aws_vpc.israel.id
}

resource "aws_vpc_security_group_ingress_rule" "mgmt" {
  for_each          = { for p in setproduct(var.admin_cidrs, [22, 443]) : "${p[0]}-${p[1]}" => p }
  security_group_id = aws_security_group.mgmt.id
  ip_protocol       = "tcp"
  from_port         = each.value[1]
  to_port           = each.value[1]
  cidr_ipv4         = each.value[0]
}

resource "aws_vpc_security_group_egress_rule" "mgmt" {
  security_group_id = aws_security_group.mgmt.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0" # updates, content, licensing
}

# Untrust: no ingress here. Stack 30 adds UDP 500/4500 from the two AWS tunnel IPs only.
resource "aws_security_group" "untrust" {
  name        = "lovely-pan-untrust"
  description = "PAN untrust: IKE/NAT-T rules are added by stack 30-s2s-vpn"
  vpc_id      = aws_vpc.israel.id
}

resource "aws_vpc_security_group_egress_rule" "untrust" {
  security_group_id = aws_security_group.untrust.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# Trust: the firewall policy is the real control; SG just scopes to the site.
resource "aws_security_group" "trust" {
  name        = "lovely-pan-trust"
  description = "PAN trust: all from the Israel site VPC"
  vpc_id      = aws_vpc.israel.id
}

resource "aws_vpc_security_group_ingress_rule" "trust" {
  security_group_id = aws_security_group.trust.id
  ip_protocol       = "-1"
  cidr_ipv4         = var.vpc_cidr
}

resource "aws_vpc_security_group_egress_rule" "trust" {
  security_group_id = aws_security_group.trust.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# ---------------- ENIs + EIPs (lab pages 5-9) ----------------
resource "aws_network_interface" "mgmt" {
  subnet_id       = aws_subnet.mgmt.id
  private_ips     = [local.mgmt_ip]
  security_groups = [aws_security_group.mgmt.id]
  description     = "PAN eth0 management"
  tags            = { Name = "lovely-pan-mgmt-eni" }
}

resource "aws_network_interface" "untrust" {
  subnet_id         = aws_subnet.untrust.id
  private_ips       = [local.untrust_ip]
  security_groups   = [aws_security_group.untrust.id]
  source_dest_check = false
  description       = "PAN ethernet1/1 untrust"
  tags              = { Name = "lovely-pan-untrust-eni" }
}

resource "aws_network_interface" "trust" {
  subnet_id         = aws_subnet.trust.id
  private_ips       = [local.trust_ip]
  security_groups   = [aws_security_group.trust.id]
  source_dest_check = false
  description       = "PAN ethernet1/2 trust"
  tags              = { Name = "lovely-pan-trust-eni" }
}

resource "aws_eip" "mgmt" {
  domain                    = "vpc"
  network_interface         = aws_network_interface.mgmt.id
  associate_with_private_ip = local.mgmt_ip
  tags                      = { Name = "lovely-pan-mgmt-eip" }
  depends_on                = [aws_internet_gateway.israel]
}

resource "aws_eip" "untrust" {
  domain                    = "vpc"
  network_interface         = aws_network_interface.untrust.id
  associate_with_private_ip = local.untrust_ip
  tags                      = { Name = "lovely-pan-untrust-eip", Role = "customer-gateway" }
  depends_on                = [aws_internet_gateway.israel]
}

# ---------------- Palo Alto VM-Series ----------------
resource "aws_key_pair" "pan" {
  key_name   = "lovely-pan"
  public_key = var.pan_ssh_public_key # RSA. Private key never touches Terraform state.
}

resource "aws_instance" "pan" {
  ami                     = var.pan_ami_id # pinned by IT, allow-listed in the SCP
  instance_type           = var.pan_instance_type
  key_name                = aws_key_pair.pan.key_name
  disable_api_termination = var.protect_firewall
  ebs_optimized           = true

  # All three ENIs must exist at boot so PAN-OS maps them to eth0 / ethernet1/1 / ethernet1/2.
  # (network_interface is deprecated in AWS provider v6 but still supported; hot-attaching
  #  data ENIs after boot is not reliable on VM-Series.)
  network_interface {
    device_index         = 0
    network_interface_id = aws_network_interface.mgmt.id
  }
  network_interface {
    device_index         = 1
    network_interface_id = aws_network_interface.untrust.id
  }
  network_interface {
    device_index         = 2
    network_interface_id = aws_network_interface.trust.id
  }

  metadata_options {
    http_tokens   = var.pan_imds_tokens
    http_endpoint = "enabled"
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
  }

  tags = {
    Name      = "lovely-israel-pan"
    Role      = "firewall"
    KeepAlive = "true" # skip the nightly cleanup Lambda; use `make stop` instead
    License   = var.pan_license_mode == "byol" ? "byol-shared" : "payg-marketplace"
  }

  # A changed AMI ID must never silently replace the firewall: with BYOL every new instance
  # consumes another activation of the shared auth code. Switching AMI/license mode is a
  # deliberate rebuild (make down + make wake). Upgrade PAN-OS in place (Device > Software).
  lifecycle {
    ignore_changes = [ami]
  }
}

# Day-to-day cost control without destroying: make stop / make start
resource "aws_ec2_instance_state" "pan" {
  instance_id = aws_instance.pan.id
  state       = var.pan_running ? "running" : "stopped"
}

# ---------------- Secrets (values never in code) ----------------
resource "random_password" "pan_admin" {
  length  = 24
  special = false # avoids XML/URL escaping issues on the PAN XML API
}

resource "aws_secretsmanager_secret" "pan_admin" {
  name                    = "lovely/israel-pan/admin-password"
  description             = "PAN-OS admin password (set by scripts/pan_day0.py)"
  recovery_window_in_days = 0 # lab: allow clean destroy/recreate
}

resource "aws_secretsmanager_secret_version" "pan_admin" {
  secret_id     = aws_secretsmanager_secret.pan_admin.id
  secret_string = random_password.pan_admin.result
}

resource "aws_secretsmanager_secret" "pan_api_key" {
  name                    = "lovely/israel-pan/api-key"
  description             = "PAN-OS XML API key (written by scripts/pan_day0.py, read by stack 40)"
  recovery_window_in_days = 0
}

# BYOL auth code. Terraform creates only the empty container: the value is put
# once with the CLI (see README), so it never lands in code or in Terraform state.
resource "aws_secretsmanager_secret" "pan_auth_code" {
  name                    = "lovely/israel-pan/auth-code"
  description             = "VM-Series BYOL auth code (put by hand, read by scripts/pan_day0.py)"
  recovery_window_in_days = 0
}
