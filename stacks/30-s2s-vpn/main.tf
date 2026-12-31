# -----------------------------------------------------------------------------
# 30-s2s-vpn (R&D account, us-east-1, plus one cross-region SG update in eu-central-1)
#   Customer Gateway = PAN untrust EIP.  VPN attached to the TGW (lab used a VGW).
#   Tunnel crypto is pinned on BOTH sides (lab pages 20-21): IKEv2, AES-256, SHA-256, DH14.
#   Inside CIDRs are fixed, so tunnel addressing is deterministic and readable.
# -----------------------------------------------------------------------------
provider "aws" {
  alias  = "israel"
  region = "eu-central-1"
  default_tags {
    tags = { Project = "Lovely", Stack = "30-s2s-vpn", ManagedBy = "Terraform", Environment = "lab" }
  }
}

data "terraform_remote_state" "hub" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/10-hub.tfstate"
    region = "us-east-1"
  }
}

data "terraform_remote_state" "israel" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/20-israel-site.tfstate"
    region = "us-east-1"
  }
}

locals {
  hub    = data.terraform_remote_state.hub.outputs
  israel = data.terraform_remote_state.israel.outputs
}

# AWS PSK rules: 8-64 chars, [A-Za-z0-9._], must not start with 0.
resource "random_password" "psk" {
  for_each = toset(["1", "2"])
  length   = 32
  special  = false
  keepers  = { cgw_ip = local.israel.pan_untrust_public_ip } # rotate with the CGW
}

locals {
  psk = { for k, p in random_password.psk : k => "k${substr(p.result, 1, 31)}" }
}

resource "aws_customer_gateway" "israel" {
  bgp_asn    = tostring(var.pan_asn)
  ip_address = local.israel.pan_untrust_public_ip
  type       = "ipsec.1"
  tags       = { Name = "lovely-cgw-israel-pan" }
}

resource "aws_vpn_connection" "israel" {
  customer_gateway_id = aws_customer_gateway.israel.id
  transit_gateway_id  = local.hub.tgw_id
  type                = "ipsec.1"
  static_routes_only  = false # dynamic = BGP (lab page 18)

  tunnel1_inside_cidr   = var.tunnel_inside_cidrs[0]
  tunnel1_preshared_key = local.psk["1"]
  tunnel2_inside_cidr   = var.tunnel_inside_cidrs[1]
  tunnel2_preshared_key = local.psk["2"]

  tunnel1_ike_versions                 = ["ikev2"]
  tunnel1_phase1_encryption_algorithms = ["AES256"]
  tunnel1_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase1_dh_group_numbers      = [14]
  tunnel1_phase1_lifetime_seconds      = 28800 # PAN: 8 hours
  tunnel1_phase2_encryption_algorithms = ["AES256"]
  tunnel1_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase2_dh_group_numbers      = [14]
  tunnel1_phase2_lifetime_seconds      = 3600 # PAN: 1 hour
  tunnel1_dpd_timeout_action           = "restart"

  tunnel2_ike_versions                 = ["ikev2"]
  tunnel2_phase1_encryption_algorithms = ["AES256"]
  tunnel2_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase1_dh_group_numbers      = [14]
  tunnel2_phase1_lifetime_seconds      = 28800
  tunnel2_phase2_encryption_algorithms = ["AES256"]
  tunnel2_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase2_dh_group_numbers      = [14]
  tunnel2_phase2_lifetime_seconds      = 3600
  tunnel2_dpd_timeout_action           = "restart"

  tags = { Name = "lovely-s2s-israel" }
}

# Name the TGW attachment the VPN created (shows nicely in the console)
resource "aws_ec2_tag" "vpn_attachment_name" {
  resource_id = aws_vpn_connection.israel.transit_gateway_attachment_id
  key         = "Name"
  value       = "lovely-tgwa-vpn-israel"
}

# Operators can read the PSKs here; the pipeline reads them from remote state.
resource "aws_secretsmanager_secret" "psk" {
  name                    = "lovely/s2s/israel-psk"
  description             = "S2S VPN pre-shared keys (tunnel1/tunnel2)"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "psk" {
  secret_id     = aws_secretsmanager_secret.psk.id
  secret_string = jsonencode({ tunnel1 = local.psk["1"], tunnel2 = local.psk["2"] })
}

# ---------- Tighten the PAN untrust SG: IKE + NAT-T only from the 2 AWS endpoints ----------
# Keys are static ("t1-500"...) because tunnel IPs are unknown until apply.
locals {
  tunnel_outside = {
    t1 = aws_vpn_connection.israel.tunnel1_address
    t2 = aws_vpn_connection.israel.tunnel2_address
  }
  ike_rules = {
    for p in setproduct(["t1", "t2"], [500, 4500]) :
    "${p[0]}-${p[1]}" => { ip = local.tunnel_outside[p[0]], port = p[1] }
  }
}

resource "aws_vpc_security_group_ingress_rule" "pan_ike" {
  provider          = aws.israel
  for_each          = local.ike_rules
  security_group_id = local.israel.untrust_sg_id
  ip_protocol       = "udp"
  from_port         = each.value.port
  to_port           = each.value.port
  cidr_ipv4         = "${each.value.ip}/32"
  description       = "IKE/NAT-T from AWS VPN endpoint"
}
