# -----------------------------------------------------------------------------
# Bucket policies.
# Sharing 1: each OU reaches only its own folder. A user signs in through Entra ID to IAM
# Identity Center and gets an SSO role in an account of his OU; the policy matches that
# session by aws:PrincipalOrgPaths (which OU the account is in) + the SSO role path.
#   Allow : own folder only (needed for R&D and DevOps: cross-account access needs it).
#   Deny  : everything outside the own folder (needed for IT: same-account IAM policies such
#           as ITOperator could otherwise reach R&D/ too).
# Non-SSO principals of IT (pipeline, replication role, admin EC2) are governed by IAM.
# -----------------------------------------------------------------------------
locals {
  user_object_actions = [
    "s3:GetObject", "s3:GetObjectVersion", "s3:GetObjectAttributes", "s3:GetObjectVersionAttributes",
    "s3:GetObjectTagging", "s3:GetObjectVersionTagging", "s3:PutObject", "s3:PutObjectTagging",
    "s3:DeleteObject", "s3:DeleteObjectVersion", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts",
  ]
  shared_bucket_arns = {
    use1 = aws_s3_bucket.use1.arn
    euc1 = aws_s3_bucket.euc1.arn
  }
}

data "aws_iam_policy_document" "shared" {
  for_each = local.shared_bucket_arns

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [each.value, "${each.value}/*"]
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

  statement {
    sid       = "OrgSsoUsersFindTheBucket"
    actions   = ["s3:GetBucketLocation"]
    resources = [each.value]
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
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = local.sso_role_arns
    }
  }

  # ---- top level: everyone sees the three folder NAMES (console navigation), no file names ----
  # Only prefix "" WITH delimiter "/" (= one level, folders only). A recursive root listing
  # (no delimiter) is denied below. Pattern from the AWS "user-specific folders" policy example.
  statement {
    sid       = "OrgSsoUsersSeeTopFolders"
    actions   = ["s3:ListBucket", "s3:ListBucketVersions"]
    resources = [each.value]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:prefix"
      values   = [""]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:delimiter"
      values   = ["/"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalOrgID"
      values   = [local.org_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = local.sso_role_arns
    }
  }

  statement {
    sid       = "OrgSsoUsersNoRecursiveRootListing"
    effect    = "Deny"
    actions   = ["s3:ListBucket", "s3:ListBucketVersions"]
    resources = [each.value]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:prefix"
      values   = [""]
    }
    condition {
      test     = "StringNotEquals"
      variable = "s3:delimiter" # missing delimiter counts as "not equal" = denied
      values   = ["/"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalOrgID"
      values   = [local.org_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = local.sso_role_arns
    }
  }

  # ---- per folder: allow own files ----
  dynamic "statement" {
    for_each = local.folders
    content {
      sid       = "${statement.value.sid}UsersOwnFolderFiles"
      actions   = local.user_object_actions
      resources = ["${each.value}/${statement.key}/*"]
      principals {
        type        = "AWS"
        identifiers = ["*"]
      }
      condition {
        test     = "ForAnyValue:StringLike"
        variable = "aws:PrincipalOrgPaths"
        values   = ["${local.org_id}/${local.org_root}/${statement.value.ou}/*"]
      }
      condition {
        test     = "ArnLike"
        variable = "aws:PrincipalArn"
        values   = local.sso_role_arns
      }
    }
  }

  # ---- per folder: allow listing (and old versions) of the own folder only ----
  dynamic "statement" {
    for_each = local.folders
    content {
      sid       = "${statement.value.sid}UsersListOwnFolder"
      actions   = ["s3:ListBucket", "s3:ListBucketVersions"]
      resources = [each.value]
      principals {
        type        = "AWS"
        identifiers = ["*"]
      }
      condition {
        test     = "StringLike"
        variable = "s3:prefix"
        values   = ["${statement.key}/", "${statement.key}/*"]
      }
      condition {
        test     = "ForAnyValue:StringLike"
        variable = "aws:PrincipalOrgPaths"
        values   = ["${local.org_id}/${local.org_root}/${statement.value.ou}/*"]
      }
      condition {
        test     = "ArnLike"
        variable = "aws:PrincipalArn"
        values   = local.sso_role_arns
      }
    }
  }

  # ---- per folder: deny every object outside the own folder ----
  dynamic "statement" {
    for_each = local.folders
    content {
      sid           = "${statement.value.sid}UsersNoOtherFolders"
      effect        = "Deny"
      actions       = ["s3:*Object*", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts"]
      not_resources = ["${each.value}/${statement.key}/*"]
      principals {
        type        = "AWS"
        identifiers = ["*"]
      }
      condition {
        test     = "ForAnyValue:StringLike"
        variable = "aws:PrincipalOrgPaths"
        values   = ["${local.org_id}/${local.org_root}/${statement.value.ou}/*"]
      }
      condition {
        test     = "ArnLike"
        variable = "aws:PrincipalArn"
        values   = local.sso_role_arns
      }
    }
  }

  # ---- per folder: deny listing anything but the own folder and the top level ----
  # (no prefix at all = whole bucket = denied; prefix "" is limited by the two statements above)
  dynamic "statement" {
    for_each = local.folders
    content {
      sid       = "${statement.value.sid}UsersListNothingElse"
      effect    = "Deny"
      actions   = ["s3:ListBucket", "s3:ListBucketVersions"]
      resources = [each.value]
      principals {
        type        = "AWS"
        identifiers = ["*"]
      }
      condition {
        test     = "StringNotLike"
        variable = "s3:prefix" # missing prefix counts as "not like" = denied
        values   = ["", "${statement.key}/", "${statement.key}/*"]
      }
      condition {
        test     = "ForAnyValue:StringLike"
        variable = "aws:PrincipalOrgPaths"
        values   = ["${local.org_id}/${local.org_root}/${statement.value.ou}/*"]
      }
      condition {
        test     = "ArnLike"
        variable = "aws:PrincipalArn"
        values   = local.sso_role_arns
      }
    }
  }
}

resource "aws_s3_bucket_policy" "use1" {
  bucket     = aws_s3_bucket.use1.id
  policy     = data.aws_iam_policy_document.shared["use1"].json
  depends_on = [aws_s3_bucket_public_access_block.use1]
}

resource "aws_s3_bucket_policy" "euc1" {
  provider   = aws.eu
  bucket     = aws_s3_bucket.euc1.id
  policy     = data.aws_iam_policy_document.shared["euc1"].json
  depends_on = [aws_s3_bucket_public_access_block.euc1]
}

# ---------------- Vault: written by replication only, lock bypass by BreakGlass only ----------------
data "aws_iam_policy_document" "vault" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.vault.arn, "${aws_s3_bucket.vault.arn}/*"]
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

  statement {
    sid       = "NoDirectUploads" # replicas arrive with s3:ReplicateObject, not PutObject
    effect    = "Deny"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.vault.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
  }

  statement {
    sid       = "OnlyBreakGlassBypassesTheLock"
    effect    = "Deny"
    actions   = ["s3:BypassGovernanceRetention"]
    resources = ["${aws_s3_bucket.vault.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "ArnNotLike"
      variable = "aws:PrincipalArn"
      values   = ["arn:aws:iam::${local.account_id}:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_BreakGlassAdmin_*"]
    }
  }
}

resource "aws_s3_bucket_policy" "vault" {
  provider   = aws.use2
  bucket     = aws_s3_bucket.vault.id
  policy     = data.aws_iam_policy_document.vault.json
  depends_on = [aws_s3_bucket_public_access_block.vault]
}
