output "vpn_connection_id" {
  value = aws_vpn_connection.israel.id
}

output "customer_gateway_bgp_asn" {
  value = var.pan_asn
}

output "tgw_asn" {
  value = local.hub.tgw_asn
}

# Non-sensitive tunnel facts (safe for for_each in stack 40)
output "tunnels" {
  value = {
    "1" = {
      outside_ip    = aws_vpn_connection.israel.tunnel1_address
      cgw_inside_ip = aws_vpn_connection.israel.tunnel1_cgw_inside_address
      aws_inside_ip = aws_vpn_connection.israel.tunnel1_vgw_inside_address
    }
    "2" = {
      outside_ip    = aws_vpn_connection.israel.tunnel2_address
      cgw_inside_ip = aws_vpn_connection.israel.tunnel2_cgw_inside_address
      aws_inside_ip = aws_vpn_connection.israel.tunnel2_vgw_inside_address
    }
  }
}

output "tunnel_psks" {
  value     = local.psk
  sensitive = true
}
