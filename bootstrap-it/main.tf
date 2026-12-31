# -----------------------------------------------------------------------------
# bootstrap-it: IAM in the IT account (222222222222), applied with BreakGlassAdmin like the
# R&D bootstrap. The pipeline role (lovely-network-tf, PowerUserAccess) never creates IAM
# (CISO 1, CISO 3); it may only PASS the roles below to the service that needs them.
#   - lovely-s3-replication     : S3 replication (two-way CRR + copy to the vault bucket)
#   - lovely-it-bucket-admin    : the IT admin EC2 that manages the Lovely bucket (sharing 8)
#   - lovely-imagebuilder-ec2   : EC2 Image Builder build instances (CISO 11, golden AMI)
#
# State: in the R&D state bucket (key bootstrap-it/terraform.tfstate). The BACKEND uses the
# lovely-net profile (R&D), the PROVIDER uses BreakGlass in IT (AWS_PROFILE=it-breakglass):
#   terraform init -backend-config=../backend.hcl -backend-config="key=bootstrap-it/terraform.tfstate" -backend-config="profile=lovely-net"
#   AWS_PROFILE=it-breakglass terraform plan -out=tfplan
#   AWS_PROFILE=it-breakglass terraform apply tfplan
# -----------------------------------------------------------------------------
terraform {
  required_version = ">= 1.10.0"
  backend "s3" {}
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region              = "us-east-1"
  allowed_account_ids = ["222222222222"] # IT only: refuse to run against any other account
  default_tags {
    tags = { Project = "Lovely", Stack = "bootstrap-it", ManagedBy = "Terraform", Environment = "lab" }
  }
}

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # Bucket names are fixed (stack 55-it-storage creates them), so IAM does not depend on that stack.
  shared_buckets = [
    "lovely-shared-${local.account_id}-use1",
    "lovely-shared-${local.account_id}-euc1",
  ]
  vault_bucket = "lovely-vault-${local.account_id}-use2"
  all_buckets  = concat(local.shared_buckets, [local.vault_bucket])

  # The KMS keys (one multi-region key: primary us-east-1, replicas eu-central-1 + us-east-2)
  # are matched by their alias, so a rebuilt key needs no IAM change.
  kms_alias  = "alias/lovely-shared"
  s3_regions = ["us-east-1", "eu-central-1", "us-east-2"]
}

# Lets an IAM policy use a key only through S3, and only if it carries the Lovely alias.
data "aws_iam_policy_document" "kms_via_s3" {
  statement {
    sid       = "UseLovelySharedKeyThroughS3Only"
    actions   = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey"]
    resources = ["arn:aws:kms:*:${local.account_id}:key/*"]
    condition {
      test     = "ForAnyValue:StringEquals"
      variable = "kms:ResourceAliases"
      values   = [local.kms_alias]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = [for r in local.s3_regions : "s3.${r}.amazonaws.com"]
    }
  }
}

# The pipeline role in IT comes from the StackSet lovely-network-deployer (CloudFormation).
# This inline policy is added next to it on purpose, like bootstrap/ does in R&D.
data "aws_iam_role" "deployer" {
  name = "lovely-network-tf"
}
