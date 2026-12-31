# -----------------------------------------------------------------------------
# Buckets. S3 Standard keeps every object in at least 3 Availability Zones (11 nines of
# durability) and users keep the same bucket name and folder paths (sharing 3).
# Versioning everywhere: any file can go back to any earlier version (sharing 6).
# -----------------------------------------------------------------------------

# ---------------- Main bucket, us-east-1 ----------------
resource "aws_s3_bucket" "use1" {
  bucket = local.buckets.use1
  lifecycle { prevent_destroy = true }
}

resource "aws_s3_bucket_versioning" "use1" {
  bucket = aws_s3_bucket.use1.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "use1" {
  bucket = aws_s3_bucket.use1.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.shared.arn
    }
    bucket_key_enabled = true # fewer KMS calls = lower cost
  }
}

# ---------------- Active copy, eu-central-1 ----------------
resource "aws_s3_bucket" "euc1" {
  provider = aws.eu
  bucket   = local.buckets.euc1
  lifecycle { prevent_destroy = true }
}

resource "aws_s3_bucket_versioning" "euc1" {
  provider = aws.eu
  bucket   = aws_s3_bucket.euc1.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "euc1" {
  provider = aws.eu
  bucket   = aws_s3_bucket.euc1.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_replica_key.eu.arn
    }
    bucket_key_enabled = true
  }
}

# ---------------- Vault, us-east-2 (DR copy + 10-day lock) ----------------
# Object Lock must be enabled when the bucket is created. GOVERNANCE (not COMPLIANCE): the
# lock holds for everyone, except a principal with s3:BypassGovernanceRetention, which the
# bucket policy allows only to BreakGlass. COMPLIANCE could not be undone even by root.
resource "aws_s3_bucket" "vault" {
  provider            = aws.use2
  bucket              = local.buckets.vault
  object_lock_enabled = true
  lifecycle { prevent_destroy = true }
}

resource "aws_s3_bucket_versioning" "vault" {
  provider = aws.use2
  bucket   = aws_s3_bucket.vault.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_object_lock_configuration" "vault" {
  provider = aws.use2
  bucket   = aws_s3_bucket.vault.id
  rule {
    default_retention {
      mode = "GOVERNANCE"
      days = local.lock_days
    }
  }
  depends_on = [aws_s3_bucket_versioning.vault]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "vault" {
  provider = aws.use2
  bucket   = aws_s3_bucket.vault.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_replica_key.use2.arn
    }
    bucket_key_enabled = true
  }
}

# ---------------- Common hardening for all three ----------------
resource "aws_s3_bucket_public_access_block" "use1" {
  bucket                  = aws_s3_bucket.use1.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_public_access_block" "euc1" {
  provider                = aws.eu
  bucket                  = aws_s3_bucket.euc1.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_public_access_block" "vault" {
  provider                = aws.use2
  bucket                  = aws_s3_bucket.vault.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ACLs off: the bucket owner (IT) owns every object, also files uploaded from R&D / DevOps.
resource "aws_s3_bucket_ownership_controls" "use1" {
  bucket = aws_s3_bucket.use1.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_ownership_controls" "euc1" {
  provider = aws.eu
  bucket   = aws_s3_bucket.euc1.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_ownership_controls" "vault" {
  provider = aws.use2
  bucket   = aws_s3_bucket.vault.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

# ---------------- Lifecycle (cost) ----------------
# Old versions stay forever (sharing 6) but move to Standard-IA after 30 days.
resource "aws_s3_bucket_lifecycle_configuration" "use1" {
  bucket = aws_s3_bucket.use1.id
  rule {
    id     = "old-versions-to-ia"
    status = "Enabled"
    filter {}
    noncurrent_version_transition {
      noncurrent_days = 30
      storage_class   = "STANDARD_IA"
    }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
  depends_on = [aws_s3_bucket_versioning.use1]
}

resource "aws_s3_bucket_lifecycle_configuration" "euc1" {
  provider = aws.eu
  bucket   = aws_s3_bucket.euc1.id
  rule {
    id     = "old-versions-to-ia"
    status = "Enabled"
    filter {}
    noncurrent_version_transition {
      noncurrent_days = 30
      storage_class   = "STANDARD_IA"
    }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
  depends_on = [aws_s3_bucket_versioning.euc1]
}

resource "aws_s3_bucket_lifecycle_configuration" "vault" {
  provider = aws.use2
  bucket   = aws_s3_bucket.vault.id
  rule {
    id     = "abort-multipart"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
  depends_on = [aws_s3_bucket_versioning.vault]
}

# ---------------- The folder tree (created once, replicated to Europe and the vault) ----------------
resource "aws_s3_object" "folder" {
  for_each   = local.folders
  bucket     = aws_s3_bucket.use1.id
  key        = "${each.key}/"
  content    = ""
  depends_on = [aws_s3_bucket_replication_configuration.use1]
}
