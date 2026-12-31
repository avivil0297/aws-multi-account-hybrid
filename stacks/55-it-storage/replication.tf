# -----------------------------------------------------------------------------
# Sharing 7: two-way Cross-Region Replication use1 <-> euc1. A file added on either side is
# copied to the other one; replica modification sync keeps tags/metadata changes in step.
# Replicas are never replicated again, so there is no loop.
# Sharing 4 + 5: each shared bucket ALSO replicates its own new files to the vault (us-east-2,
# Glacier Instant Retrieval = cheapest class with immediate reads). Delete markers are NOT sent
# to the vault: a file deleted in the shared bucket stays in the vault, locked for 10 days.
# (The project text says replication does not work with Object Lock: that was true until 2021;
# replication INTO an Object Lock bucket is supported today, and this is it.)
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_replication_configuration" "use1" {
  bucket = aws_s3_bucket.use1.id
  role   = local.replication_role_arn

  rule {
    id       = "to-europe"
    priority = 1
    status   = "Enabled"
    filter {}
    delete_marker_replication { status = "Enabled" }
    source_selection_criteria {
      sse_kms_encrypted_objects { status = "Enabled" }
      replica_modifications { status = "Enabled" }
    }
    destination {
      bucket        = aws_s3_bucket.euc1.arn
      storage_class = "STANDARD"
      encryption_configuration { replica_kms_key_id = aws_kms_replica_key.eu.arn }
    }
  }

  rule {
    id       = "to-vault"
    priority = 2
    status   = "Enabled"
    filter {}
    delete_marker_replication { status = "Disabled" }
    source_selection_criteria {
      sse_kms_encrypted_objects { status = "Enabled" }
    }
    destination {
      bucket        = aws_s3_bucket.vault.arn
      storage_class = "GLACIER_IR"
      encryption_configuration { replica_kms_key_id = aws_kms_replica_key.use2.arn }
    }
  }

  depends_on = [
    aws_s3_bucket_versioning.use1,
    aws_s3_bucket_versioning.euc1,
    aws_s3_bucket_object_lock_configuration.vault,
  ]
}

resource "aws_s3_bucket_replication_configuration" "euc1" {
  provider = aws.eu
  bucket   = aws_s3_bucket.euc1.id
  role     = local.replication_role_arn

  rule {
    id       = "to-usa"
    priority = 1
    status   = "Enabled"
    filter {}
    delete_marker_replication { status = "Enabled" }
    source_selection_criteria {
      sse_kms_encrypted_objects { status = "Enabled" }
      replica_modifications { status = "Enabled" }
    }
    destination {
      bucket        = aws_s3_bucket.use1.arn
      storage_class = "STANDARD"
      encryption_configuration { replica_kms_key_id = aws_kms_key.shared.arn }
    }
  }

  rule {
    id       = "to-vault"
    priority = 2
    status   = "Enabled"
    filter {}
    delete_marker_replication { status = "Disabled" }
    source_selection_criteria {
      sse_kms_encrypted_objects { status = "Enabled" }
    }
    destination {
      bucket        = aws_s3_bucket.vault.arn
      storage_class = "GLACIER_IR"
      encryption_configuration { replica_kms_key_id = aws_kms_replica_key.use2.arn }
    }
  }

  depends_on = [
    aws_s3_bucket_versioning.use1,
    aws_s3_bucket_versioning.euc1,
    aws_s3_bucket_object_lock_configuration.vault,
  ]
}
