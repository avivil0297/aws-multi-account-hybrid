# -----------------------------------------------------------------------------
# ECS Fargate (CISO 9): the DR containers. 2 small tasks over 2 AZs, private subnets,
# no public IP, only the ALB may reach them on 8443.
# -----------------------------------------------------------------------------
resource "aws_security_group" "task" {
  name        = "lovely-dr-task"
  description = "DR tasks: 8443 from the ALB only"
  vpc_id      = aws_vpc.dr.id
  tags        = { Name = "lovely-dr-task" }
}

resource "aws_vpc_security_group_ingress_rule" "task_from_alb" {
  security_group_id            = aws_security_group.task.id
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
  referenced_security_group_id = aws_security_group.alb.id
}

resource "aws_vpc_security_group_egress_rule" "task_to_endpoints" {
  security_group_id = aws_security_group.task.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.vpc_cidr # interface endpoints
}

resource "aws_vpc_security_group_egress_rule" "task_to_s3" {
  security_group_id = aws_security_group.task.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id # image layers via the gateway endpoint
}

resource "aws_cloudwatch_log_group" "dr" {
  name              = "/lovely/dr/retro-site"
  retention_in_days = 7
}

resource "aws_ecs_cluster" "dr" {
  name = "lovely-dr"
  setting {
    name  = "containerInsights"
    value = "disabled" # cost: the ALB metrics and container logs are enough for a lab
  }
}

resource "aws_ecs_task_definition" "dr" {
  family                   = "lovely-dr-retro-site"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256                 # 0.25 vCPU
  memory                   = 512                 # MiB
  execution_role_arn       = local.exec_role_arn # pull from ECR + write logs; no task role (no AWS calls)

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name         = "web"
    image        = "${local.registry.dr_repository_url}:${var.dr_image_tag}"
    essential    = true
    user         = "101" # the image's unprivileged nginx user, never root
    portMappings = [{ containerPort = 8443, hostPort = 8443, protocol = "tcp" }]
    linuxParameters = {
      capabilities = { add = [], drop = ["ALL"] } # nginx on 8443 needs no Linux capabilities
    }
    # ECS fills these in by itself; written out so the plan stays clean (no replace on every apply)
    environment    = []
    mountPoints    = []
    volumesFrom    = []
    systemControls = []
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.dr.name
        awslogs-region        = "eu-central-1"
        awslogs-stream-prefix = "web"
      }
    }
  }])
}

resource "aws_ecs_service" "dr" {
  name            = "lovely-dr-retro-site"
  cluster         = aws_ecs_cluster.dr.id
  task_definition = aws_ecs_task_definition.dr.arn
  desired_count   = var.desired_tasks
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = aws_subnet.private[*].id
    security_groups  = [aws_security_group.task.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.dr.arn
    container_name   = "web"
    container_port   = 8443
  }

  deployment_circuit_breaker { # a broken image rolls back by itself
    enable   = true
    rollback = true
  }

  wait_for_steady_state = false
  depends_on            = [aws_lb_listener.https, aws_vpc_endpoint.interface, aws_vpc_endpoint.s3]
}
