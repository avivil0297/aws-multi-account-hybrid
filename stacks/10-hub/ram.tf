# -----------------------------------------------------------------------------
# Share the hub TGW with the IT and DevOps OUs (AWS RAM, Organizations sharing enabled
# in the management account). R&D is the network account: one TGW, owned and routed here.
# The TGW keeps auto_accept_shared_attachments = disable: every spoke attachment is
# accepted explicitly by the spoke stacks (50, 60) with the R&D provider.
# -----------------------------------------------------------------------------
resource "aws_ram_resource_share" "tgw" {
  name                      = "lovely-tgw-use1"
  allow_external_principals = false # only accounts inside the Lovely organization
  tags                      = { Name = "lovely-tgw-use1" }
}

resource "aws_ram_resource_association" "tgw" {
  resource_arn       = aws_ec2_transit_gateway.hub.arn
  resource_share_arn = aws_ram_resource_share.tgw.arn
}

resource "aws_ram_principal_association" "spoke_ous" {
  for_each           = toset(var.tgw_share_ou_arns)
  principal          = each.value
  resource_share_arn = aws_ram_resource_share.tgw.arn
}
