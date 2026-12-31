# -----------------------------------------------------------------------------
# The DR way in: origin.rnd.example.com (failover SECONDARY) -> ALB (HTTPS, eu-central-1 certificate from
# 05-dns), 443 open ONLY to CloudFront's origin-facing prefix list, like the primary.
# -----------------------------------------------------------------------------
data "aws_ec2_managed_prefix_list" "cloudfront" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "aws_security_group" "alb" {
  name        = "lovely-dr-alb"
  description = "DR ALB: HTTPS only from CloudFront (origin-facing prefix list)"
  vpc_id      = aws_vpc.dr.id
  tags        = { Name = "lovely-dr-alb" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_cloudfront" {
  security_group_id = aws_security_group.alb.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = data.aws_ec2_managed_prefix_list.cloudfront.id
}

resource "aws_vpc_security_group_egress_rule" "alb_to_task" {
  security_group_id            = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
  referenced_security_group_id = aws_security_group.task.id
}

resource "aws_lb" "dr" {
  name                       = "lovely-dr"
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = aws_subnet.public[*].id
  security_groups            = [aws_security_group.alb.id]
  drop_invalid_header_fields = true
  tags                       = { Name = "lovely-dr" }
}

resource "aws_lb_target_group" "dr" {
  name                 = "lovely-dr-web"
  port                 = 8443
  protocol             = "HTTPS"
  target_type          = "ip" # Fargate (awsvpc): targets are task IPs
  vpc_id               = aws_vpc.dr.id
  deregistration_delay = 15

  health_check {
    protocol            = "HTTPS"
    path                = "/health"
    matcher             = "200"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.dr.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = local.dns.certificate_arn_eu

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.dr.arn
  }
}

# R&D 7: SECONDARY of the Route 53 failover pair for origin.rnd.example.com (the
# PRIMARY is the us-east-1 ALB, stack 70). CloudFront always asks for the same name; Route 53
# hands out this ALB only while the primary is unhealthy or gone. The wildcard certificate
# covers origin.rnd... in both regions.
resource "aws_route53_record" "origin_secondary" {
  zone_id        = local.dns.zone_id
  name           = local.origin_fqdn
  type           = "A"
  set_identifier = "dr-eu-central-1"
  failover_routing_policy {
    type = "SECONDARY"
  }
  alias {
    name                   = aws_lb.dr.dns_name
    zone_id                = aws_lb.dr.zone_id
    evaluate_target_health = true
  }
}
