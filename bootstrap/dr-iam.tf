# -----------------------------------------------------------------------------
# IAM for the DR site (R&D 7, added 2026-12-13), applied with BreakGlass like the rest of
# bootstrap: the pipeline role (PowerUserAccess) never creates IAM (CISO 1, CISO 3).
#   - lovely-dr-ecs-exec: the ECS task EXECUTION role. Fargate uses it to pull the image
#     from ECR and to write the container logs to CloudWatch, nothing else (AWS managed
#     AmazonECSTaskExecutionRolePolicy). The container itself gets NO task role: it only
#     serves static files and never calls AWS.
#   - lovely-network-tf may pass exactly this role to ECS tasks (iam:PassRole).
# -----------------------------------------------------------------------------
data "aws_iam_policy_document" "ecs_tasks_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition { # confused-deputy guard: only ECS tasks of THIS account
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "dr_ecs_exec" {
  name                 = "lovely-dr-ecs-exec"
  description          = "DR site (Fargate): pull the image from ECR + write container logs"
  assume_role_policy   = data.aws_iam_policy_document.ecs_tasks_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "dr_ecs_exec" {
  role       = aws_iam_role.dr_ecs_exec.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "deployer_pass_dr_role" {
  statement {
    sid       = "PassDrExecRoleToEcsTasks"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.dr_ecs_exec.arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
  statement {
    sid       = "ReadDrExecRole"
    actions   = ["iam:GetRole"]
    resources = [aws_iam_role.dr_ecs_exec.arn]
  }
}

resource "aws_iam_role_policy" "deployer_pass_dr_role" {
  name   = "pass-dr-ecs-exec-role"
  role   = aws_iam_role.deployer.id
  policy = data.aws_iam_policy_document.deployer_pass_dr_role.json
}

output "dr_ecs_exec_role_arn" {
  value = aws_iam_role.dr_ecs_exec.arn
}
