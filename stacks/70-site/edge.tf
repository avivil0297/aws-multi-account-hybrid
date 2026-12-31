# -----------------------------------------------------------------------------
# The way in (R&D 6 HTTPS, CISO 5 in transit on EVERY hop, CISO 10 FQDN).
#
#   user -> https://lovely.rnd.example.com   (Route 53 alias, stack 06-edge, persistent)
#        -> CloudFront + WAF (flat-rate FREE plan, stack 06-edge)
#        -> https://origin.rnd.example.com    (THIS stack: alias to the ALB of the day)
#        -> ALB in the public subnets, 443 open ONLY to CloudFront's origin-facing prefix list
#        -> web servers (private subnets) on HTTPS 443 (nginx, self-signed), health check /health
# -----------------------------------------------------------------------------
data "terraform_remote_state" "dns" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/05-dns.tfstate"
    region = "us-east-1"
  }
}

locals {
  dns         = data.terraform_remote_state.dns.outputs
  origin_fqdn = "origin.${local.dns.zone_name}"
}

data "aws_ec2_managed_prefix_list" "cloudfront" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

# ---------------- ALB ----------------
resource "aws_security_group" "alb" {
  name        = "lovely-site-alb"
  description = "ALB: HTTPS only from CloudFront (origin-facing prefix list)"
  vpc_id      = local.hub.wordpress_vpc_id
  tags        = { Name = "lovely-site-alb" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_cloudfront" {
  security_group_id = aws_security_group.alb.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = data.aws_ec2_managed_prefix_list.cloudfront.id
}

resource "aws_vpc_security_group_egress_rule" "alb_to_web" {
  security_group_id            = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.web.id
}

resource "aws_vpc_security_group_ingress_rule" "web_from_alb" {
  security_group_id            = aws_security_group.web.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.alb.id
}

resource "aws_lb" "web" {
  name                       = "lovely-site"
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = local.hub.public_subnet_ids
  security_groups            = [aws_security_group.alb.id]
  drop_invalid_header_fields = true
  tags                       = { Name = "lovely-site" }
}

resource "aws_lb_target_group" "web" {
  name                 = "lovely-site-web"
  port                 = 443
  protocol             = "HTTPS" # nginx on the server terminates TLS again (no plain HTTP inside the VPC)
  vpc_id               = local.hub.wordpress_vpc_id
  deregistration_delay = 30

  health_check {
    protocol            = "HTTPS"
    path                = "/health" # shallow (nginx only): a DB blip must not drain every server
    matcher             = "200"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
  }
  # No stickiness: players are identified by a token header, any server can answer.
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.web.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06" # TLS 1.2+ only (CISO 4)
  certificate_arn   = local.dns.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}

resource "aws_autoscaling_attachment" "web" {
  autoscaling_group_name = aws_autoscaling_group.web.name
  lb_target_group_arn    = aws_lb_target_group.web.arn
}

# R&D 7: PRIMARY of a Route 53 failover pair (the SECONDARY is in stack 80-dr). With
# evaluate_target_health the record counts as unhealthy when the ALB has no healthy target,
# and Route 53 answers with the DR ALB instead (no separate health check needed).
resource "aws_route53_record" "origin" {
  zone_id        = local.dns.zone_id
  name           = local.origin_fqdn
  type           = "A"
  set_identifier = "primary-us-east-1"
  failover_routing_policy {
    type = "PRIMARY"
  }
  alias {
    name                   = aws_lb.web.dns_name
    zone_id                = aws_lb.web.zone_id
    evaluate_target_health = true
  }
}
