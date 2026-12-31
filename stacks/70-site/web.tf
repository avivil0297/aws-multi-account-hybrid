# -----------------------------------------------------------------------------
# The web tier (R&D 2, 3, 6).
#   Launch template + Auto Scaling group over 2 AZs in the private subnets (no public IPs,
#   network 9), min 2 (CISO: "at least 2 instances in a different zone"), max 4.
#   Scaling (R&D 6, "based on the usage time"): target tracking on CPU + a schedule for
#   Israeli business hours (Sun-Thu 08:00-20:00).
#   Each server: nginx on 443 (static site + reverse proxy) -> retro-api on 127.0.0.1:3000.
#   Image: IT's golden AMI (CISO 11, newest build, looked up in modules/golden-ami) + user-data.
#   A new golden build = new launch template version = rolling instance refresh.
#   SSH key: the R&D key pair from stack 10 (CISO 7).
#   The instance role (bootstrap, BreakGlass) may only read the RDS-managed DB secret; the
#   artifact bucket grants it read access through its bucket policy (artifacts.tf).
#   SSH only from the EC2 Instance Connect Endpoint.
# -----------------------------------------------------------------------------
resource "aws_vpc_security_group_ingress_rule" "web_ssh_from_eice" {
  count                        = try(local.hub.eice_sg_id, null) == null ? 0 : 1
  security_group_id            = aws_security_group.web.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = try(local.hub.eice_sg_id, null)
}

module "golden_ami" {
  source = "../../modules/golden-ami"
}

resource "aws_launch_template" "web" {
  name_prefix   = "lovely-site-"
  description   = "Site web server (golden AL2023, nginx + Node.js retro-api, EFS, DB creds from Secrets Manager)"
  image_id      = var.web_ami_id != "" ? var.web_ami_id : module.golden_ami.id
  instance_type = var.web_instance_type
  key_name      = try(local.hub.rnd_key_name, null) # CISO 7

  iam_instance_profile {
    name = "lovely-wordpress-ec2" # bootstrap/wordpress-iam.tf (name kept: IAM changes need BreakGlass)
  }

  vpc_security_group_ids = [aws_security_group.web.id]

  metadata_options {
    http_tokens                 = "required" # IMDSv2
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size = 10
      volume_type = "gp3"
      encrypted   = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user-data.sh.tftpl", {
    app_version   = local.app_version # any change in app/retro-site/ = new template = instance refresh
    bucket        = aws_s3_bucket.artifacts.id
    prefix        = local.app_prefix
    efs_id        = aws_efs_file_system.site.id
    efs_ap_id     = aws_efs_access_point.site.id
    db_secret_arn = aws_rds_cluster.site.master_user_secret[0].secret_arn
    db_writer     = aws_rds_cluster.site.endpoint
    db_reader     = aws_rds_cluster.site.reader_endpoint
    db_name       = var.db_name
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "lovely-site-web", Tier = "web" }
  }
  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "lovely-site-web", Tier = "web" }
  }
}

resource "aws_autoscaling_group" "web" {
  name                      = "lovely-site-web"
  min_size                  = 2
  max_size                  = 4
  desired_capacity          = 2
  vpc_zone_identifier       = local.hub.private_subnet_ids
  health_check_type         = "ELB" # replace instances the ALB sees as unhealthy (stage 4)
  health_check_grace_period = 600   # first boot installs packages + npm ci
  # Do not fail the apply on one failed launch: the ASG retries by itself. Seen on the very
  # first ASG of the account (2026-12-04): "Authentication Failure" while AWS was creating the
  # Auto Scaling service-linked role; the retry one minute later launched both instances.
  wait_for_capacity_timeout = "0"

  launch_template {
    id      = aws_launch_template.web.id
    version = aws_launch_template.web.latest_version
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50
    }
  }

  tag {
    key                 = "Name"
    value               = "lovely-site-web"
    propagate_at_launch = true
  }

  depends_on = [aws_efs_mount_target.site, aws_rds_cluster_instance.writer, aws_s3_object.app, aws_s3_bucket_policy.artifacts]
}

resource "aws_autoscaling_policy" "cpu" {
  name                   = "cpu-50"
  autoscaling_group_name = aws_autoscaling_group.web.name
  policy_type            = "TargetTrackingScaling"
  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = 50
  }
}

resource "aws_autoscaling_schedule" "business_hours" {
  scheduled_action_name  = "business-hours"
  autoscaling_group_name = aws_autoscaling_group.web.name
  recurrence             = "0 8 * * 0-4" # Sun-Thu 08:00
  time_zone              = "Asia/Jerusalem"
  min_size               = 2
  max_size               = 4
  desired_capacity       = 3
}

resource "aws_autoscaling_schedule" "after_hours" {
  scheduled_action_name  = "after-hours"
  autoscaling_group_name = aws_autoscaling_group.web.name
  recurrence             = "0 20 * * *" # every day 20:00
  time_zone              = "Asia/Jerusalem"
  min_size               = 2
  max_size               = 4
  desired_capacity       = 2
}
