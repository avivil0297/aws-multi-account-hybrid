# -----------------------------------------------------------------------------
# Resource sharing (S3) IAM: replication role (sharing 4, 5, 7) and IT admin EC2 role (sharing 8).
# -----------------------------------------------------------------------------

# ---------------- Replication role (used by S3 itself) ----------------
data "aws_iam_policy_document" "s3_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }
    condition { # confused-deputy guard: only buckets of THIS account
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "replication" {
  name                 = "lovely-s3-replication"
  description          = "S3 replication: two-way CRR between the Lovely buckets + copy to the vault"
  assume_role_policy   = data.aws_iam_policy_document.s3_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "replication" {
  source_policy_documents = [data.aws_iam_policy_document.kms_via_s3.json]

  statement {
    sid       = "ReadReplicationConfig"
    actions   = ["s3:GetReplicationConfiguration", "s3:ListBucket"]
    resources = [for b in local.shared_buckets : "arn:aws:s3:::${b}"]
  }
  statement {
    sid = "ReadSourceVersions"
    actions = [
      "s3:GetObjectVersionForReplication", "s3:GetObjectVersionAcl", "s3:GetObjectVersionTagging",
      "s3:GetObjectRetention", "s3:GetObjectLegalHold",
    ]
    resources = [for b in local.shared_buckets : "arn:aws:s3:::${b}/*"]
  }
  statement {
    sid       = "WriteReplicas"
    actions   = ["s3:ReplicateObject", "s3:ReplicateDelete", "s3:ReplicateTags"]
    resources = [for b in local.all_buckets : "arn:aws:s3:::${b}/*"]
  }
}

resource "aws_iam_role_policy" "replication" {
  name   = "replicate-lovely-buckets"
  role   = aws_iam_role.replication.id
  policy = data.aws_iam_policy_document.replication.json
}

# ---------------- IT admin EC2 (sharing 8) ----------------
data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "bucket_admin" {
  name                 = "lovely-it-bucket-admin"
  description          = "IT admin EC2 (private subnet): manages the files in the Lovely bucket"
  assume_role_policy   = data.aws_iam_policy_document.ec2_trust.json
  max_session_duration = 3600
}

resource "aws_iam_instance_profile" "bucket_admin" {
  name = "lovely-it-bucket-admin"
  role = aws_iam_role.bucket_admin.name
}

data "aws_iam_policy_document" "bucket_admin" {
  source_policy_documents = [data.aws_iam_policy_document.kms_via_s3.json]

  statement {
    sid       = "SeeTheBuckets"
    actions   = ["s3:ListAllMyBuckets", "s3:GetBucketLocation"]
    resources = ["*"]
  }
  # Manage the FILES of all folders (IT/, R&D/, DevOps/), incl. old versions (sharing 6), in the
  # MAIN bucket only. Bucket settings (policy, encryption, replication, lock) stay with the pipeline.
  # Not the Europe copy (kept in sync by two-way replication) and not the vault (read by BreakGlass
  # in a DR drill): a gateway endpoint serves its own region only, so cross-region S3 calls would
  # leave through the NAT (data cost) and the endpoint-only guard below denies them anyway
  # (tested 2026-12-16).
  statement {
    sid = "ManageSharedFiles"
    actions = [
      "s3:ListBucket", "s3:ListBucketVersions", "s3:ListBucketMultipartUploads",
      "s3:GetBucketVersioning", "s3:GetReplicationConfiguration", "s3:GetLifecycleConfiguration",
      "s3:GetObject", "s3:GetObjectVersion", "s3:GetObjectAttributes", "s3:GetObjectVersionAttributes",
      "s3:GetObjectTagging", "s3:GetObjectVersionTagging", "s3:PutObjectTagging",
      "s3:PutObject", "s3:DeleteObject", "s3:DeleteObjectVersion", "s3:RestoreObject",
      "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts",
    ]
    resources = ["arn:aws:s3:::${local.shared_buckets[0]}", "arn:aws:s3:::${local.shared_buckets[0]}/*"]
  }
  # Stolen-credentials guard: these instance credentials work for S3 ONLY through a VPC endpoint
  # of the VPC the instance runs in (the free S3 gateway endpoint of the IT VPC). From a laptop,
  # another VPC or through the NAT they are denied. aws:ec2InstanceSourceVPC = where the
  # credentials were delivered (set by EC2 for instance-profile sessions).
  statement {
    sid       = "DenyS3OutsideTheInstanceVpc"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = ["*"]
    condition {
      test     = "StringNotEquals"
      variable = "aws:ec2InstanceSourceVPC"
      values   = ["$${aws:SourceVpc}"]
    }
    condition {
      test     = "Null"
      variable = "ec2:SourceInstanceARN"
      values   = ["false"]
    }
    condition {
      test     = "BoolIfExists"
      variable = "aws:ViaAWSService"
      values   = ["false"]
    }
  }
  statement {
    sid       = "DenyS3WithoutVpcEndpoint"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = ["*"]
    condition {
      test     = "Null"
      variable = "aws:SourceVpc"
      values   = ["true"]
    }
    condition {
      test     = "BoolIfExists"
      variable = "aws:ViaAWSService"
      values   = ["false"]
    }
  }
}

resource "aws_iam_role_policy" "bucket_admin" {
  name   = "manage-lovely-bucket"
  role   = aws_iam_role.bucket_admin.id
  policy = data.aws_iam_policy_document.bucket_admin.json
}
