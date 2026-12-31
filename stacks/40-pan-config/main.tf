# -----------------------------------------------------------------------------
# 40-pan-config: Day-2 configuration of the Israel-site Palo Alto, as code.
# Replaces every GUI/CLI step in the lab (pages 10-15 and 20-26):
#   interfaces, zones, mgmt profile, routes, IKE/IPsec crypto, IKE gateways,
#   IPsec tunnels, BGP + redistribution, security + NAT policy, commit.
# All tunnel values come from stack 30 outputs - nothing is copied by hand
# from the "Download configuration" file.
# -----------------------------------------------------------------------------
data "terraform_remote_state" "israel" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/20-israel-site.tfstate"
    region = "us-east-1"
  }
}

data "terraform_remote_state" "vpn" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/30-s2s-vpn.tfstate"
    region = "us-east-1"
  }
}

locals {
  israel  = data.terraform_remote_state.israel.outputs
  vpn     = data.terraform_remote_state.vpn.outputs
  tunnels = local.vpn.tunnels     # {"1" = {...}, "2" = {...}}
  psks    = local.vpn.tunnel_psks # sensitive
  vsys    = "vsys1"
  vr      = "default"
}

# ---------------- Interfaces (lab p.10-11, p.21, p.24) ----------------
resource "panos_management_profile" "allow_ping" {
  name = "Allow-Ping"
  ping = true
}

resource "panos_ethernet_interface" "untrust" {
  name               = "ethernet1/1"
  vsys               = local.vsys
  mode               = "layer3"
  static_ips         = [local.israel.pan_untrust_if_cidr] # static, matches the fixed ENI IP
  management_profile = panos_management_profile.allow_ping.name
  comment            = "untrust - EIP ${local.israel.pan_untrust_public_ip}"
}

resource "panos_ethernet_interface" "trust" {
  name               = "ethernet1/2"
  vsys               = local.vsys
  mode               = "layer3"
  static_ips         = [local.israel.pan_trust_if_cidr]
  management_profile = panos_management_profile.allow_ping.name
  adjust_tcp_mss     = true
  ipv4_mss_adjust    = 121 # 1500 - 121 = MSS 1379 (AWS recommendation)
  comment            = "trust - Israel site"
}

resource "panos_tunnel_interface" "aws" {
  for_each           = local.tunnels
  name               = "tunnel.${each.key}"
  vsys               = local.vsys
  static_ips         = ["${each.value.cgw_inside_ip}/30"]
  management_profile = panos_management_profile.allow_ping.name
  mtu                = 1427
  comment            = "AWS TGW VPN tunnel ${each.key} -> ${each.value.outside_ip}"
}

resource "panos_virtual_router_entry" "ifaces" {
  for_each       = toset(concat(["ethernet1/1", "ethernet1/2"], [for k in keys(local.tunnels) : "tunnel.${k}"]))
  virtual_router = local.vr
  interface      = each.key
  depends_on     = [panos_ethernet_interface.untrust, panos_ethernet_interface.trust, panos_tunnel_interface.aws]
}

# ---------------- Zones ----------------
resource "panos_zone" "untrust" {
  name       = "untrust"
  mode       = "layer3"
  interfaces = [panos_ethernet_interface.untrust.name]
}

resource "panos_zone" "trust" {
  name       = "trust"
  mode       = "layer3"
  interfaces = [panos_ethernet_interface.trust.name]
}

resource "panos_zone" "vpn" {
  name       = "VPN-AWS"
  mode       = "layer3"
  interfaces = [for t in panos_tunnel_interface.aws : t.name]
}

# ---------------- Static routes (lab p.12) ----------------
resource "panos_static_route_ipv4" "default" {
  name           = "Default-to-IGW"
  virtual_router = local.vr
  destination    = "0.0.0.0/0"
  interface      = panos_ethernet_interface.untrust.name
  next_hop       = local.israel.untrust_gateway
  depends_on     = [panos_virtual_router_entry.ifaces]
}

resource "panos_static_route_ipv4" "site" {
  name           = "To-Israel-Internal"
  virtual_router = local.vr
  destination    = local.israel.vpc_cidr
  interface      = panos_ethernet_interface.trust.name
  next_hop       = local.israel.trust_gateway
  depends_on     = [panos_virtual_router_entry.ifaces]
}

# ---------------- IKE / IPsec (lab p.20-23) ----------------
resource "panos_ike_crypto_profile" "aws" {
  name            = "AWS-IKE"
  dh_groups       = ["group14"]
  authentications = ["sha256"]
  encryptions     = ["aes-256-cbc"]
  lifetime_type   = "hours"
  lifetime_value  = 8
}

resource "panos_ipsec_crypto_profile" "aws" {
  name            = "AWS-IPSEC"
  protocol        = "esp"
  encryptions     = ["aes-256-cbc"]
  authentications = ["sha256"]
  dh_group        = "group14"
  lifetime_type   = "hours"
  lifetime_value  = 1
}

resource "panos_ike_gateway" "aws" {
  for_each               = local.tunnels
  name                   = "AWS-TGW-T${each.key}"
  version                = "ikev2"
  peer_ip_type           = "ip"
  peer_ip_value          = each.value.outside_ip
  interface              = panos_ethernet_interface.untrust.name
  local_ip_address_type  = "ip"
  local_ip_address_value = local.israel.pan_untrust_if_cidr
  auth_type              = "pre-shared-key"
  pre_shared_key         = local.psks[each.key]
  # Behind 1:1 NAT (EIP): local ID MUST be the public IP or AWS rejects IKE (lab p.22)
  local_id_type        = "ipaddr"
  local_id_value       = local.israel.pan_untrust_public_ip
  peer_id_type         = "ipaddr"
  peer_id_value        = each.value.outside_ip
  enable_nat_traversal = true
  # PAN-OS 11.2 rejects the provider's default 0 ("should be between 10 and 3600"). 20 s = GUI default.
  nat_traversal_keep_alive = 20
  ikev2_crypto_profile     = panos_ike_crypto_profile.aws.name
  enable_liveness_check    = true
  liveness_check_interval  = 5
}

resource "panos_ipsec_tunnel" "aws" {
  for_each                = local.tunnels
  name                    = "AWS-TGW-T${each.key}"
  tunnel_interface        = panos_tunnel_interface.aws[each.key].name
  type                    = "auto-key"
  ak_ike_gateway          = panos_ike_gateway.aws[each.key].name
  ak_ipsec_crypto_profile = panos_ipsec_crypto_profile.aws.name
  anti_replay             = true
  # Route-based VPN: no proxy IDs (lab p.23)
}

# ---------------- BGP (lab p.24-25) ----------------
resource "panos_bgp" "this" {
  virtual_router       = local.vr
  enable               = true
  router_id            = local.israel.pan_untrust_public_ip
  as_number            = tostring(local.vpn.customer_gateway_bgp_asn)
  reject_default_route = true
  install_route        = true # without it, AWS routes never reach the RIB
  aggregate_med        = true
  depends_on           = [panos_virtual_router_entry.ifaces]
}

resource "panos_bgp_peer_group" "aws" {
  virtual_router = panos_bgp.this.virtual_router
  name           = "AWS-TGW"
  type           = "ebgp"
  enable         = true
}

resource "panos_bgp_peer" "aws" {
  for_each                = local.tunnels
  virtual_router          = panos_bgp.this.virtual_router
  bgp_peer_group          = panos_bgp_peer_group.aws.name
  name                    = "AWS-T${each.key}"
  peer_as                 = tostring(local.vpn.tgw_asn)
  local_address_interface = panos_tunnel_interface.aws[each.key].name
  local_address_ip        = "${each.value.cgw_inside_ip}/30"
  peer_address_ip         = each.value.aws_inside_ip
  keep_alive_interval     = 10
  hold_time               = 30
  depends_on              = [panos_ipsec_tunnel.aws]
}

# Advertise the Israel site prefix to AWS
resource "panos_redistribution_profile_ipv4" "site" {
  virtual_router = local.vr
  name           = "Redist-Israel"
  priority       = 1
  action         = "redist"
  types          = ["static"]
  destinations   = [local.israel.vpc_cidr]
  depends_on     = [panos_static_route_ipv4.site]
}

resource "panos_bgp_redist_rule" "site" {
  virtual_router = panos_bgp.this.virtual_router
  name           = panos_redistribution_profile_ipv4.site.name
  enable         = true
  route_table    = "unicast"
  set_origin     = "incomplete"
}

# ---------------- Policy (lab p.13-14, p.26) ----------------
resource "panos_security_rule_group" "this" {
  position_keyword = "top"

  rule {
    name                  = "Trust-to-Internet"
    source_zones          = [panos_zone.trust.name]
    source_addresses      = [local.israel.vpc_cidr]
    source_users          = ["any"]
    destination_zones     = [panos_zone.untrust.name]
    destination_addresses = ["any"]
    applications          = ["any"]
    services              = ["application-default"]
    categories            = ["any"]
    action                = "allow"
  }

  rule {
    name                  = "Israel-to-AWS"
    source_zones          = [panos_zone.trust.name]
    source_addresses      = [local.israel.vpc_cidr]
    source_users          = ["any"]
    destination_zones     = [panos_zone.vpn.name]
    destination_addresses = var.aws_cidrs
    applications          = ["any"]
    services              = ["application-default"]
    categories            = ["any"]
    action                = "allow"
  }

  rule {
    name                  = "AWS-to-Israel"
    source_zones          = [panos_zone.vpn.name]
    source_addresses      = var.aws_cidrs
    source_users          = ["any"]
    destination_zones     = [panos_zone.trust.name]
    destination_addresses = [local.israel.vpc_cidr]
    applications          = ["any"]
    services              = ["application-default"]
    categories            = ["any"]
    action                = "allow"
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Only traffic to zone "untrust" is NATed, so VPN traffic keeps its real source IP.
resource "panos_nat_rule_group" "this" {
  rule {
    name = "Outbound-NAT"
    original_packet {
      source_zones          = [panos_zone.trust.name]
      destination_zone      = panos_zone.untrust.name
      destination_interface = "any"
      source_addresses      = [local.israel.vpc_cidr]
      destination_addresses = ["any"]
    }
    translated_packet {
      source {
        dynamic_ip_and_port {
          interface_address {
            interface  = panos_ethernet_interface.untrust.name
            ip_address = local.israel.pan_untrust_if_cidr
          }
        }
      }
      destination {}
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ---------------- Commit ----------------
# panos v1 has no commit resource: commit out-of-band via the XML API and wait for the job.
# Runs on every apply; PAN-OS returns "no changes" quickly when nothing is pending.
resource "terraform_data" "commit" {
  triggers_replace = [plantimestamp()]

  provisioner "local-exec" {
    command     = "${path.module}/../../scripts/pan-commit.sh"
    environment = { PAN_HOST = "${var.pan_api_host}:${var.pan_api_port}" } # via the EICE tunnel; PANOS_API_KEY from env
  }

  depends_on = [
    panos_zone.untrust, panos_zone.trust, panos_zone.vpn,
    panos_static_route_ipv4.default, panos_static_route_ipv4.site,
    panos_ipsec_tunnel.aws, panos_bgp_peer.aws, panos_bgp_redist_rule.site,
    panos_security_rule_group.this, panos_nat_rule_group.this,
  ]
}
