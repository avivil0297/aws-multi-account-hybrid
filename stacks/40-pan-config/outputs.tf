output "pan_mgmt_url" {
  value = "https://localhost:${var.pan_api_port} (run: make gui)"
}

output "tunnels" {
  value = { for k, t in local.tunnels : "tunnel.${k}" => "${t.cgw_inside_ip}/30 <-> AWS ${t.aws_inside_ip} (peer ${t.outside_ip})" }
}
