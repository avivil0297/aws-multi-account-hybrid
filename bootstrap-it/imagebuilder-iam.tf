# -----------------------------------------------------------------------------
# CISO 11 (golden AMI, built and owned by IT): instance profile for the EC2 Image Builder
# build/test instances. Created now so one BreakGlass session covers all IT IAM.
# -----------------------------------------------------------------------------
resource "aws_iam_role" "imagebuilder" {
  name                 = "lovely-imagebuilder-ec2"
  description          = "EC2 Image Builder build/test instances (golden AMI with the Lovely logo)"
  assume_role_policy   = data.aws_iam_policy_document.ec2_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "imagebuilder" {
  for_each = toset([
    "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore",      # Image Builder drives the build over SSM
    "arn:aws:iam::aws:policy/EC2InstanceProfileForImageBuilder", # components, logs
  ])
  role       = aws_iam_role.imagebuilder.name
  policy_arn = each.value
}

resource "aws_iam_instance_profile" "imagebuilder" {
  name = "lovely-imagebuilder-ec2"
  role = aws_iam_role.imagebuilder.name
}

# ---------------- What the pipeline role may pass, and to whom ----------------
data "aws_iam_policy_document" "deployer_pass_roles" {
  statement {
    sid       = "PassReplicationRoleToS3"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.replication.arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["s3.amazonaws.com"]
    }
  }
  statement {
    sid       = "PassEc2RolesToEc2"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.bucket_admin.arn, aws_iam_role.imagebuilder.arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }
  statement {
    sid       = "PassImageBuilderRole"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.imagebuilder.arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["imagebuilder.amazonaws.com"]
    }
  }
  statement {
    sid     = "ReadTheseRoles"
    actions = ["iam:GetRole", "iam:GetInstanceProfile"]
    resources = [
      aws_iam_role.replication.arn, aws_iam_role.bucket_admin.arn, aws_iam_role.imagebuilder.arn,
      aws_iam_instance_profile.bucket_admin.arn, aws_iam_instance_profile.imagebuilder.arn,
    ]
  }
}

resource "aws_iam_role_policy" "deployer_pass_roles" {
  name   = "pass-it-service-roles"
  role   = data.aws_iam_role.deployer.name
  policy = data.aws_iam_policy_document.deployer_pass_roles.json
}

output "replication_role_arn" {
  value = aws_iam_role.replication.arn
}

output "bucket_admin_instance_profile" {
  value = aws_iam_instance_profile.bucket_admin.name
}

output "imagebuilder_instance_profile" {
  value = aws_iam_instance_profile.imagebuilder.name
}
