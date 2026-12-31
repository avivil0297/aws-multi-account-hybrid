# -----------------------------------------------------------------------------
# 50-it-network: IT account network (networks 3, 4, 6)
#   us-east-1 10.30.0.0/22 (private /23 segment + TGW subnets), attached to the R&D hub TGW
#   eu-central-1 10.31.0.0/24
# -----------------------------------------------------------------------------
data "terraform_remote_state" "hub" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/10-hub.tfstate"
    region = "us-east-1"
  }
}

module "network" {
  source = "../../modules/spoke-network"
  providers = {
    aws.use1 = aws.use1
    aws.eu   = aws.eu
    aws.hub  = aws.hub
  }

  name      = "it"
  use1_cidr = "10.30.0.0/22"
  eu_cidr   = "10.31.0.0/24"
  tgw_id    = data.terraform_remote_state.hub.outputs.tgw_id

  ssh_public_key   = file("${path.module}/../../keys/lovely-it.pub")                     # CISO 7
  internal_zone_id = try(data.terraform_remote_state.hub.outputs.internal_zone_id, null) # CISO 10
}
