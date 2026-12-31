# -----------------------------------------------------------------------------
# Artifact bucket: the servers download the app (API, static site, nginx + systemd config)
# from here at boot. The source of truth is app/retro-site/ in this repo; Terraform uploads
# every file and the launch template carries a hash of all of them, so changing any file
# rolls the ASG (instance refresh). Rebuilt by make wake, emptied and destroyed by make down.
#
#   Private: public access blocked, bucket-owner-enforced (no ACLs), SSE-S3, TLS only.
#   Reads only by the site instance role, and only through the S3 gateway endpoint of the
#   site VPC (CISO 8). Same-account bucket policy grant: no IAM change in bootstrap needed.
# -----------------------------------------------------------------------------
data "aws_caller_identity" "current" {}

# app_files: site/** (not site/*) includes sub-folders, e.g. site/vendor/ (self-hosted EmulatorJS for PSP)
locals {
  app_dir       = "${path.module}/../../app/retro-site"
  app_prefix    = "retro-site"
  app_files     = sort(setunion([for g in ["api/*.js", "api/package*.json", "site/**", "deploy/*"] : fileset(local.app_dir, g)]...))
  app_version   = sha256(join("", [for f in local.app_files : filemd5("${local.app_dir}/${f}")]))
  web_role_arn  = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/lovely-wordpress-ec2" # bootstrap
  content_types = { html = "text/html", js = "application/javascript", css = "text/css", json = "application/json" }
}

resource "aws_s3_bucket" "artifacts" {
  bucket        = "lovely-site-artifacts-${data.aws_caller_identity.current.account_id}-use1"
  force_destroy = true # only copies of files that live in git
  tags          = { Name = "lovely-site-artifacts" }
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

data "aws_iam_policy_document" "artifacts" {
  statement {
    sid       = "DenyUnencryptedTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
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
    sid       = "SiteServersReadThroughTheVpcEndpoint"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
    principals {
      type        = "AWS"
      identifiers = [local.web_role_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceVpce"
      values   = [local.hub.s3_endpoint_id]
    }
  }
}

resource "aws_s3_bucket_policy" "artifacts" {
  bucket     = aws_s3_bucket.artifacts.id
  policy     = data.aws_iam_policy_document.artifacts.json
  depends_on = [aws_s3_bucket_public_access_block.artifacts]
}

resource "aws_s3_object" "app" {
  for_each     = toset(local.app_files)
  bucket       = aws_s3_bucket.artifacts.id
  key          = "${local.app_prefix}/${each.value}"
  source       = "${local.app_dir}/${each.value}"
  etag         = filemd5("${local.app_dir}/${each.value}")
  content_type = lookup(local.content_types, reverse(split(".", each.value))[0], "application/octet-stream")
}
