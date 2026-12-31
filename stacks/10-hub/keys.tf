# -----------------------------------------------------------------------------
# CISO 7: a different SSH key pair per OU. This is the R&D one in us-east-1 (the site ASG in
# stack 70 uses it too). Only the PUBLIC key is in the repo (keys/); the private key stays on
# the admin's machine. The SCP KeyPair-RnD (org/) denies launching R&D instances with any
# other key pair name (lovely-pan, the firewall's own key, is the one exception).
# -----------------------------------------------------------------------------
resource "aws_key_pair" "rnd" {
  key_name   = "lovely-rnd"
  public_key = file("${path.module}/../../keys/lovely-rnd.pub")
}

module "golden_ami" {
  source = "../../modules/golden-ami"
}

output "rnd_key_name" {
  value = aws_key_pair.rnd.key_name
}

output "golden_ami_id" {
  value = module.golden_ami.id
}
