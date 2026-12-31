# -----------------------------------------------------------------------------
# IAM for the WordPress web tier (added 2026-12-04). IAM lives HERE, applied with
# BreakGlass, because the pipeline role (PowerUserAccess) cannot create IAM by design:
# the pipeline only USES roles a privileged human approved (CISO 1, CISO 3).
#   - lovely-wordpress-ec2: the web servers may only read the RDS-managed DB secret
#   - lovely-network-tf may pass exactly this role to EC2 (iam:PassRole), nothing else
# -----------------------------------------------------------------------------
data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "wordpress_ec2" {
  name                 = "lovely-wordpress-ec2"
  description          = "WordPress web servers: read the RDS-managed DB credentials only"
  assume_role_policy   = data.aws_iam_policy_document.ec2_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "wordpress_ec2" {
  statement {
    sid       = "ReadRdsManagedDbSecret"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = ["arn:aws:secretsmanager:us-east-1:${local.account_id}:secret:rds!cluster-*"]
  }
  # CISO 8 + stolen-credentials guard (same pattern as the IT bucket admin, bootstrap-it):
  # Secrets Manager only through an interface endpoint of the VPC the instance runs in
  # (stack 10 endpoints.tf). From a laptop, another VPC or through the NAT: denied.
  statement {
    sid       = "DenySecretsOutsideTheInstanceVpc"
    effect    = "Deny"
    actions   = ["secretsmanager:*"]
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
    sid       = "DenySecretsWithoutVpcEndpoint"
    effect    = "Deny"
    actions   = ["secretsmanager:*"]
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

resource "aws_iam_role_policy" "wordpress_ec2" {
  name   = "read-db-secret"
  role   = aws_iam_role.wordpress_ec2.id
  policy = data.aws_iam_policy_document.wordpress_ec2.json
}

resource "aws_iam_instance_profile" "wordpress_ec2" {
  name = "lovely-wordpress-ec2"
  role = aws_iam_role.wordpress_ec2.name
}

# The pipeline may attach this one role to EC2 instances / launch templates, and read it.
data "aws_iam_policy_document" "deployer_pass_wordpress_role" {
  statement {
    sid       = "PassWordpressRoleToEc2"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.wordpress_ec2.arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }
  statement {
    sid       = "ReadWordpressRoleAndProfile"
    actions   = ["iam:GetRole", "iam:GetInstanceProfile"]
    resources = [aws_iam_role.wordpress_ec2.arn, aws_iam_instance_profile.wordpress_ec2.arn]
  }
}

resource "aws_iam_role_policy" "deployer_pass_wordpress_role" {
  name   = "pass-wordpress-ec2-role"
  role   = aws_iam_role.deployer.id
  policy = data.aws_iam_policy_document.deployer_pass_wordpress_role.json
}

output "wordpress_instance_profile_name" {
  value = aws_iam_instance_profile.wordpress_ec2.name
}
