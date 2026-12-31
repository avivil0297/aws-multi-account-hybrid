# -----------------------------------------------------------------------------
# bootstrap: run ONCE in the R&D (network) account, with BreakGlassAdmin.
#   - S3 bucket for remote state (versioned, KMS-encrypted, TLS-only, S3-native locking)
#   - IAM role "lovely-network-tf": the only principal allowed to change the
#     core network (enforced by the RnD-Network-Guard SCP in org/).
# State: local on the very first apply (chicken-and-egg), then migrated into the bucket
# (key bootstrap/terraform.tfstate). Nothing secret in it.
# -----------------------------------------------------------------------------
terraform {
  required_version = ">= 1.10.0"

  # First run used local state (the bucket did not exist yet). After that the state was
  # migrated INTO the bucket it created:
  #   terraform init -migrate-state -backend-config=../backend.hcl -backend-config="key=bootstrap/terraform.tfstate"
  backend "s3" {}
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region              = "us-east-1"
  allowed_account_ids = ["333333333333"] # R&D only: refuse to run against any other account
  default_tags {
    tags = { Project = "Lovely", Stack = "bootstrap", ManagedBy = "Terraform", Environment = "lab" }
  }
}

variable "deployer_role_name" {
  type    = string
  default = "lovely-network-tf"
}

variable "allowed_permission_sets" {
  description = "IAM Identity Center permission sets allowed to assume the deployer role"
  type        = list(string)
  default     = ["NetworkAdmin", "BreakGlassAdmin"]
}

data "aws_caller_identity" "current" {}

locals {
  account_id   = data.aws_caller_identity.current.account_id
  state_bucket = "lovely-tfstate-${local.account_id}-use1"
}

# ---------------- State bucket ----------------
resource "aws_s3_bucket" "state" {
  bucket = local.state_bucket
  lifecycle { prevent_destroy = true }
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "aws:kms" } # AWS-managed aws/s3 key
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration { noncurrent_days = 90 }
  }
}

data "aws_iam_policy_document" "state_bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_bucket.json
}

# ---------------- Deployer role ----------------
data "aws_iam_policy_document" "deployer_trust" {
  statement {
    sid     = "IdentityCenterNetworkOperators"
    actions = ["sts:AssumeRole", "sts:SetSourceIdentity"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values = [
        for ps in var.allowed_permission_sets :
        "arn:aws:iam::${local.account_id}:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_${ps}_*"
      ]
    }
  }
  # Phase 2: add a statement for GitHub Actions OIDC (token.actions.githubusercontent.com)
}

resource "aws_iam_role" "deployer" {
  name                 = var.deployer_role_name
  description          = "Terraform deployer for the Lovely core network (TGW, VPN, Israel site)"
  assume_role_policy   = data.aws_iam_policy_document.deployer_trust.json
  max_session_duration = 3600
}

# Phase 1: PowerUserAccess (no IAM). The stacks create no IAM resources by design.
# Phase 2: replace with a least-privilege policy generated from CloudTrail (IAM Access Analyzer).
resource "aws_iam_role_policy_attachment" "deployer" {
  role       = aws_iam_role.deployer.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

output "state_bucket" {
  value = aws_s3_bucket.state.bucket
}

output "deployer_role_arn" {
  value = aws_iam_role.deployer.arn
}

output "aws_cli_profile_snippet" {
  description = "Append to ~/.aws/config (source_profile = your NetworkAdmin SSO profile in R&D)"
  value       = <<-EOT
    [profile lovely-net]
    role_arn       = ${aws_iam_role.deployer.arn}
    source_profile = rnd-networkadmin
    region         = us-east-1
  EOT
}
