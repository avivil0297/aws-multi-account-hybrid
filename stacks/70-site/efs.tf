# -----------------------------------------------------------------------------
# Shared file system (R&D 3: "save the relevant page data on an external shared file
# system"). The players' cloud save states live here, so a player who saved on one web
# server loads the same save from any other server in the ASG, in either AZ.
#   Encrypted at rest (KMS) and in transit (the policy refuses non-TLS mounts), CISO 5.
#   One mount target per AZ (CISO 6).
# -----------------------------------------------------------------------------
resource "aws_security_group" "efs" {
  name        = "lovely-site-efs"
  description = "EFS: NFS 2049 only from the web tier"
  vpc_id      = local.hub.wordpress_vpc_id
  tags        = { Name = "lovely-site-efs" }
}

resource "aws_vpc_security_group_ingress_rule" "efs_from_web" {
  security_group_id            = aws_security_group.efs.id
  ip_protocol                  = "tcp"
  from_port                    = 2049
  to_port                      = 2049
  referenced_security_group_id = aws_security_group.web.id
}

resource "aws_efs_file_system" "site" {
  creation_token   = "lovely-site"
  encrypted        = true # KMS (aws/elasticfilesystem)
  performance_mode = "generalPurpose"
  throughput_mode  = "elastic"

  lifecycle_policy {
    transition_to_ia = "AFTER_30_DAYS" # old save states move to the cheaper class
  }

  tags = { Name = "lovely-site" }
}

resource "aws_efs_mount_target" "site" {
  count           = length(local.hub.private_subnet_ids)
  file_system_id  = aws_efs_file_system.site.id
  subnet_id       = local.hub.private_subnet_ids[count.index]
  security_groups = [aws_security_group.efs.id]
}

data "aws_iam_policy_document" "efs_tls_only" {
  statement {
    sid       = "DenyUnencryptedTransport"
    effect    = "Deny"
    actions   = ["*"]
    resources = [aws_efs_file_system.site.arn]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
  statement {
    sid       = "AllowMountFromTheVpc"
    effect    = "Allow"
    actions   = ["elasticfilesystem:ClientMount", "elasticfilesystem:ClientWrite"]
    resources = [aws_efs_file_system.site.arn]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "elasticfilesystem:AccessedViaMountTarget"
      values   = ["true"]
    }
  }
}

resource "aws_efs_file_system_policy" "site" {
  file_system_id = aws_efs_file_system.site.id
  policy         = data.aws_iam_policy_document.efs_tls_only.json
}

# Access point: every client is the retro service user (uid/gid 2001, created with the same
# id on every server by user-data) inside /retro.
# Root on the servers is never root on EFS (root squash stays on, CISO 4); the directory
# is created with the right owner, so no chown and no ClientRootAccess are needed.
resource "aws_efs_access_point" "site" {
  file_system_id = aws_efs_file_system.site.id

  posix_user {
    uid = 2001
    gid = 2001
  }

  root_directory {
    path = "/retro"
    creation_info {
      owner_uid   = 2001
      owner_gid   = 2001
      permissions = "0750"
    }
  }

  tags = { Name = "lovely-site" }
}
