# -----------------------------------------------------------------------------
# CISO 11: the newest golden AMI that IT built (stack 57-it-golden-ami, EC2 Image Builder)
# and shared with the whole organization. Every Linux EC2 of the project launches from it.
#   - looked up in the region of the provider passed in (us-east-1 or eu-central-1)
#   - a new pipeline run = a new AMI = the next apply replaces test VMs and starts an
#     instance refresh of the site ASG (that IS the golden-image rollout)
#   - RnD-Linux-Only (SCP) allows images owned by the IT account, so no AMI IDs to pin
# -----------------------------------------------------------------------------
terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

data "aws_ami" "golden" {
  owners      = ["222222222222"] # IT account
  most_recent = true
  filter {
    name   = "name"
    values = ["lovely-golden-al2023-*"]
  }
  filter {
    name   = "state"
    values = ["available"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

output "id" {
  value = data.aws_ami.golden.id
}

output "name" {
  value = data.aws_ami.golden.name
}
