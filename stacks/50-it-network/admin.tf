# -----------------------------------------------------------------------------
# Resource sharing 8: the IT admin EC2 that manages the Lovely bucket (stack 55-it-storage).
#   - private subnet of the IT segment, no public IP, SSH only from the EICE (CISO 9 network)
#   - instance profile lovely-it-bucket-admin (bootstrap-it): files of all folders, vault
#     read-only, and its credentials work for S3 ONLY through this VPC's gateway endpoint
#   - minimal cost: t3.micro, gateway endpoint is free (no NAT data for S3), destroyed by
#     make sleep / make down with the rest of stack 50
# -----------------------------------------------------------------------------
variable "enable_bucket_admin" {
  type    = bool
  default = true
}

locals {
  it_account = "222222222222"
  admin_env = {
    LOVELY_BUCKET    = "lovely-shared-${local.it_account}-use1"
    LOVELY_BUCKET_EU = "lovely-shared-${local.it_account}-euc1"
    LOVELY_VAULT     = "lovely-vault-${local.it_account}-use2"
  }
}

resource "aws_security_group" "bucket_admin" {
  provider    = aws.use1
  count       = var.enable_bucket_admin ? 1 : 0
  name        = "lovely-it-bucket-admin"
  description = "IT bucket admin EC2: SSH from EICE only, HTTPS out (S3 via the gateway endpoint, patches via NAT)"
  vpc_id      = module.network.use1_vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "bucket_admin_ssh" {
  provider                     = aws.use1
  count                        = var.enable_bucket_admin ? 1 : 0
  security_group_id            = aws_security_group.bucket_admin[0].id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = module.network.eice_sg_id
}

resource "aws_vpc_security_group_egress_rule" "bucket_admin_https" {
  provider          = aws.use1
  count             = var.enable_bucket_admin ? 1 : 0
  security_group_id = aws_security_group.bucket_admin[0].id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "bucket_admin" {
  provider               = aws.use1
  count                  = var.enable_bucket_admin ? 1 : 0
  ami                    = module.network.golden_ami_id # CISO 11
  instance_type          = "t3.micro"
  key_name               = module.network.key_name # CISO 7: lovely-it
  subnet_id              = module.network.private_subnet_ids[0]
  vpc_security_group_ids = [aws_security_group.bucket_admin[0].id]
  iam_instance_profile   = "lovely-it-bucket-admin" # bootstrap-it
  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }
  root_block_device {
    encrypted   = true
    volume_type = "gp3"
  }
  user_data = <<-EOT
    #!/bin/bash
    cat > /etc/profile.d/lovely.sh <<'EOF'
    export AWS_DEFAULT_REGION=us-east-1
    ${join("\n", [for k, v in local.admin_env : "export ${k}=${v}"])}
    EOF
  EOT
  tags      = { Name = "lovely-it-bucket-admin" }
}

# CISO 10: bucket-admin.it.lovely.internal (record in the R&D zone)
resource "aws_route53_record" "bucket_admin" {
  provider = aws.hub
  count    = var.enable_bucket_admin && try(data.terraform_remote_state.hub.outputs.internal_zone_id, null) != null ? 1 : 0
  zone_id  = data.terraform_remote_state.hub.outputs.internal_zone_id
  name     = "bucket-admin.it.lovely.internal"
  type     = "A"
  ttl      = 60
  records  = [aws_instance.bucket_admin[0].private_ip]
}

output "bucket_admin_instance_id" {
  value = try(aws_instance.bucket_admin[0].id, null)
}

output "s3_endpoint_id" {
  value = module.network.s3_endpoint_id
}
