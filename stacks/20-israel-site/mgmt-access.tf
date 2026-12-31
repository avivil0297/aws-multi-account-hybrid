# -----------------------------------------------------------------------------
# PAN management access without any inbound rule from the internet
#   EICE (EC2 Instance Connect Endpoint) only tunnels ports 22 and 3389, so:
#     SSH  : laptop -> EICE -> PAN mgmt 172.16.1.10:22                (day0)
#     HTTPS: laptop -> EICE -> Israel test VM:22, SSH port-forward
#            -> PAN mgmt 172.16.1.10:443                             (GUI, XML API, stack 40)
#   Access = IAM identity (SSO + MFA), logged in CloudTrail, from any network,
#   so a changing home IP no longer matters. `make tunnel` / `make gui` open it.
#   The mgmt EIP stays for OUTBOUND only (licensing, content updates).
# -----------------------------------------------------------------------------
resource "aws_vpc_security_group_egress_rule" "eice_to_pan_ssh" {
  security_group_id            = aws_security_group.eice[0].id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.mgmt.id
}

resource "aws_vpc_security_group_ingress_rule" "pan_ssh_from_eice" {
  security_group_id            = aws_security_group.mgmt.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.eice[0].id
}

# HTTPS to the GUI / XML API only from the jump (the Israel test VM, itself reachable only via EICE).
resource "aws_vpc_security_group_ingress_rule" "pan_https_from_jump" {
  count                        = var.enable_test_instance ? 1 : 0
  security_group_id            = aws_security_group.mgmt.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.test[0].id
}

output "pan_mgmt_private_ip" {
  value = local.mgmt_ip
}

# The first version used for_each over 22/443; port 443 through EICE is not supported.
# Keep the existing port-22 rules instead of deleting and re-creating identical ones.
moved {
  from = aws_vpc_security_group_egress_rule.eice_to_pan_mgmt["22"]
  to   = aws_vpc_security_group_egress_rule.eice_to_pan_ssh
}

moved {
  from = aws_vpc_security_group_ingress_rule.pan_mgmt_from_eice["22"]
  to   = aws_vpc_security_group_ingress_rule.pan_ssh_from_eice
}
