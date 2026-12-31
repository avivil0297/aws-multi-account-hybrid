# -----------------------------------------------------------------------------
# Sharing 2: a dedicated symmetric customer managed key. Multi-region: the replicas share the
# key material, so the copies in Europe and in the vault are encrypted with "the same" key
# and stay readable if us-east-1 is gone. Yearly automatic rotation.
# -----------------------------------------------------------------------------
data "aws_iam_policy_document" "key" {
  for_each = toset(["us-east-1", "eu-central-1", "us-east-2"])

  statement {
    sid       = "ItAccountAdministersTheKey" # IAM policies in IT decide (pipeline, replication, admin EC2)
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }

  # Users of all three OUs (SSO sessions) may use the key, but only through S3 in this region.
  # WHICH folder they reach is decided by the bucket policy.
  statement {
    sid       = "OrgSsoUsersThroughS3Only"
    actions   = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalOrgID"
      values   = [local.org_id]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${each.key}.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = local.sso_role_arns
    }
  }
}

resource "aws_kms_key" "shared" {
  description             = "Lovely shared bucket (IT/ R&D/ DevOps/), multi-region primary"
  multi_region            = true
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.key["us-east-1"].json
  lifecycle { prevent_destroy = true }
}

resource "aws_kms_replica_key" "eu" {
  provider                = aws.eu
  description             = "Lovely shared bucket, replica of the multi-region key (eu-central-1)"
  primary_key_arn         = aws_kms_key.shared.arn
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.key["eu-central-1"].json
  lifecycle { prevent_destroy = true }
}

resource "aws_kms_replica_key" "use2" {
  provider                = aws.use2
  description             = "Lovely vault, replica of the multi-region key (us-east-2)"
  primary_key_arn         = aws_kms_key.shared.arn
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.key["us-east-2"].json
  lifecycle { prevent_destroy = true }
}

# Same alias in every region: IAM policies in bootstrap-it match the key by this alias.
resource "aws_kms_alias" "use1" {
  name          = "alias/lovely-shared"
  target_key_id = aws_kms_key.shared.key_id
}

resource "aws_kms_alias" "eu" {
  provider      = aws.eu
  name          = "alias/lovely-shared"
  target_key_id = aws_kms_replica_key.eu.key_id
}

resource "aws_kms_alias" "use2" {
  provider      = aws.use2
  name          = "alias/lovely-shared"
  target_key_id = aws_kms_replica_key.use2.key_id
}
