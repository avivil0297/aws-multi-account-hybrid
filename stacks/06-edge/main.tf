# -----------------------------------------------------------------------------
# 06-edge (R&D account): PERSISTENT, like 05-dns. Not part of make sleep / down.
#   CloudFront + WAF in front of the site, on the CloudFront flat-rate FREE plan ($0:
#   CDN, WAF, DDoS protection, Route 53 DNS; up to 1M requests and 100 GB a month).
#   The plan is per distribution and must cover exactly one distribution + one web ACL,
#   so both stay here and are created once.
#
#   CloudFront points at a NAME, origin.rnd.example.com. Stack 70 (rebuilt on every
#   make wake) points that name at the new ALB, so this stack never changes.
#   DR (R&D 7): origin.rnd... is a Route 53 FAILOVER record: us-east-1 ALB while it has
#   healthy targets, else the eu-central-1 ALB (stack 80-dr). Both down = 502.
#
#   R&D 6 HTTPS, R&D 8 latency (edges in Israel and the Middle East), CISO 4 + 5, CISO 10.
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
  origin_fqdn = "${var.origin_label}.${local.dns.zone_name}"
}

# ---------------- WAF (scope CLOUDFRONT) ----------------
resource "aws_wafv2_web_acl" "site" {
  name        = "lovely-site"
  description = "Lovely site: AWS managed rules + per-IP rate limit"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  dynamic "rule" {
    for_each = {
      AWSManagedRulesCommonRuleSet          = 10 # OWASP top 10 style protections
      AWSManagedRulesKnownBadInputsRuleSet  = 20 # exploit payloads (Log4j etc.)
      AWSManagedRulesAmazonIpReputationList = 30 # known malicious IPs
      # AWSManagedRulesWordPressRuleSet / SQLiRuleSet are Pro tier and above: adding one made
      # the distribution and the web ACL "not eligible" for FREE (2026-12-04). FREE allows 5
      # WAF rules in total.
    }
    content {
      name     = rule.key
      priority = rule.value
      override_action {
        none {}
      }
      statement {
        managed_rule_group_statement {
          vendor_name = "AWS"
          name        = rule.key

          # Game save uploads (PUT /api/saves/<sha256>, binary, up to 8 MB): the Common rule
          # set's SizeRestrictions_BODY blocks every body over 8 KB, so it only COUNTS here
          # (still logged in the WAF metrics). A scope-down to exclude just /api/saves/ is
          # NOT allowed on the FREE plan (WAFFeatureNotIncludedInPricingPlanException,
          # 2026-12-13). Body size is enforced by the app instead: nginx 16 KB everywhere
          # except /api/saves/ (9 MB), and server.js caps JSON at 16 KB and saves at 8 MB.
          dynamic "rule_action_override" {
            for_each = rule.key == "AWSManagedRulesCommonRuleSet" ? ["SizeRestrictions_BODY"] : []
            content {
              name = rule_action_override.value
              action_to_use {
                count {}
              }
            }
          }
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = rule.key
        sampled_requests_enabled   = true
      }
    }
  }

  rule {
    name     = "rate-limit-per-ip"
    priority = 50
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit
        aggregate_key_type = "IP"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-limit-per-ip"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "lovely-site"
    sampled_requests_enabled   = true
  }
}

# ---------------- CloudFront ----------------
data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

data "aws_cloudfront_origin_request_policy" "all_viewer_cf" {
  # every viewer header (X-Player-Token) + CloudFront-Viewer-Country (R&D 8: the app picks
  # Hebrew for Israel, English elsewhere)
  name = "Managed-AllViewerAndCloudFrontHeaders-2022-06"
}

resource "aws_cloudfront_distribution" "site" {
  enabled = true
  comment = "Lovely site (16-BIT PLAYGROUND)"
  aliases = [var.site_fqdn]
  # Flat-rate plans cover ALL edge locations; PriceClass_200 kept the distribution
  # "not eligible" for FREE (2026-12-04, second attempt, after the WAF was fixed).
  price_class     = "PriceClass_All"
  http_version    = "http2and3"
  is_ipv6_enabled = true
  web_acl_id      = aws_wafv2_web_acl.site.arn

  # ONE origin NAME, two regions behind it: Route 53 failover routing decides which ALB
  # origin.rnd.example.com resolves to (PRIMARY = us-east-1, stack 70; SECONDARY =
  # eu-central-1, stack 80-dr). CloudFront origin groups (origin failover) are NOT allowed
  # on the FREE plan ("Distributions with the Free pricing plan can't have ... Origin
  # Failover", 2026-12-13). Short timeout + 2 attempts so a dead origin errors out fast.
  origin {
    origin_id           = "alb"
    domain_name         = local.origin_fqdn
    connection_attempts = 2
    connection_timeout  = 5
    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only" # encrypted CloudFront -> ALB too
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  # Static site (index.html, app.js, style.css): cached at the edge (R&D 8). nginx sends
  # "no-cache" for index.html, so a new version shows up without an invalidation.
  default_cache_behavior {
    target_origin_id       = "alb"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
    compress               = true
  }

  # API: never cached, every method, all viewer headers forwarded.
  ordered_cache_behavior {
    path_pattern             = "/api/*"
    target_origin_id         = "alb"
    viewer_protocol_policy   = "https-only"
    allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_viewer_cf.id
    compress                 = true
  }

  viewer_certificate {
    acm_certificate_arn      = local.dns.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  tags = { Name = "lovely-site" }
}

resource "aws_route53_record" "site" {
  for_each = toset(["A", "AAAA"])
  zone_id  = local.dns.zone_id
  name     = var.site_fqdn
  type     = each.value
  alias {
    name                   = aws_cloudfront_distribution.site.domain_name
    zone_id                = aws_cloudfront_distribution.site.hosted_zone_id
    evaluate_target_health = false
  }
}

# ---------------- Flat-rate FREE plan ----------------
# No Terraform resource yet (hashicorp/terraform-provider-aws#49232): the PricingPlanManager
# API is called with the AWS CLI, idempotently (skips if the distribution already has a plan).
# FREE activates immediately, no approval step, $0.
resource "terraform_data" "free_plan" {
  triggers_replace = [aws_cloudfront_distribution.site.arn, aws_wafv2_web_acl.site.arn]

  provisioner "local-exec" {
    command = "${path.module}/../../scripts/cf-free-plan.sh"
    environment = {
      DIST_ARN = aws_cloudfront_distribution.site.arn
      ACL_ARN  = aws_wafv2_web_acl.site.arn
      ZONE_ARN = "arn:aws:route53:::hostedzone/${local.dns.zone_id}"
    }
  }
}
