# -----------------------------------------------------------------------------
# 57-it-golden-ami: CISO 11. The golden AMI is built and owned by IT only, contains the Lovely
# logo, and is shared with the whole organization as the baseline image.
#   component      : logo (motd + SVG) + OS updates + SSH hardening, validated and tested
#   recipe         : latest Amazon Linux 2023 (Image Builder managed parent, not a pinned ID)
#   infrastructure : build instance in the PRIVATE IT subnet (stack 50), no public IP, IMDSv2,
#                    instance profile lovely-imagebuilder-ec2 (bootstrap-it); SSM + dnf via NAT
#   distribution   : lovely-golden-al2023-<date> in us-east-1 + eu-central-1, launch permission
#                    for the organization (consumers: owner 222222222222 + name filter; the
#                    RnD-Linux-Only SCP already allows images owned by IT)
#   pipeline       : started on demand (make golden-ami). No schedule: the IT VPC is rebuilt
#                    daily, a scheduled build would hit a missing subnet. In production: monthly.
# Not encrypted on purpose: an AMI encrypted with the default EBS key cannot be shared, and a
# CMK-encrypted shared AMI needs KMS grants for the Auto Scaling service role in every
# consumer account. The image holds no data; every instance encrypts its own root volume at
# launch with its account key (stack 70: encrypted = true), so data at rest stays encrypted.
# PERSISTENT and free (definitions only). Plan/apply needs stack 50 (subnet) to be up.
# -----------------------------------------------------------------------------
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

data "terraform_remote_state" "it_network" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "network/50-it-network.tfstate"
    region = "us-east-1"
  }
}

data "aws_subnet" "build" {
  id = data.terraform_remote_state.it_network.outputs.private_subnet_ids[0]
}

# Default SG of the IT VPC: egress all, no inbound from outside the SG. The build instance only
# makes outbound calls (SSM, dnf), Image Builder never connects in.
data "aws_security_group" "build" {
  vpc_id = data.aws_subnet.build.vpc_id
  name   = "default"
}

locals {
  org_arn = "arn:aws:organizations::111111111111:organization/o-exampleorg1"
}

resource "aws_imagebuilder_component" "baseline" {
  name                  = "lovely-baseline"
  description           = "Lovely logo, OS updates, SSH hardening"
  platform              = "Linux"
  version               = var.component_version
  supported_os_versions = ["Amazon Linux 2023"]
  data = templatefile("${path.module}/component.yaml.tftpl", {
    logo_svg_gz = base64gzip(file("${path.module}/../../assets/lovely-logo.svg"))
    motd_gz     = base64gzip(file("${path.module}/../../assets/motd.txt"))
  })
  lifecycle { create_before_destroy = true }
}

resource "aws_imagebuilder_image_recipe" "golden" {
  name         = "lovely-golden-al2023"
  description  = "Amazon Linux 2023 + Lovely baseline"
  version      = var.recipe_version
  parent_image = "arn:aws:imagebuilder:${data.aws_region.current.region}:aws:image/amazon-linux-2023-x86/x.x.x"

  component {
    component_arn = "arn:aws:imagebuilder:${data.aws_region.current.region}:aws:component/update-linux/x.x.x"
  }
  component {
    component_arn = aws_imagebuilder_component.baseline.arn
  }

  block_device_mapping {
    device_name = "/dev/xvda"
    ebs {
      volume_type           = "gp3"
      volume_size           = 8
      delete_on_termination = true
    }
  }

  lifecycle { create_before_destroy = true }
}

resource "aws_imagebuilder_infrastructure_configuration" "build" {
  name                          = "lovely-golden-build"
  description                   = "Private IT subnet, IMDSv2, no public IP"
  instance_profile_name         = "lovely-imagebuilder-ec2" # bootstrap-it
  instance_types                = ["t3.small"]
  subnet_id                     = data.aws_subnet.build.id
  security_group_ids            = [data.aws_security_group.build.id]
  terminate_instance_on_failure = true

  instance_metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }
}

resource "aws_imagebuilder_distribution_configuration" "org" {
  name        = "lovely-golden-org"
  description = "Copy to the R&D regions and share with the whole organization"

  dynamic "distribution" {
    for_each = toset(var.distribution_regions)
    content {
      region = distribution.value
      ami_distribution_configuration {
        name        = "lovely-golden-al2023-{{ imagebuilder:buildDate }}"
        description = "Lovely golden image (AL2023 + logo + baseline), owned by IT"
        ami_tags = {
          Name     = "lovely-golden-al2023"
          Company  = "Lovely"
          Owner    = "IT"
          Base     = "Amazon Linux 2023"
          Recipe   = "lovely-golden-al2023/${var.recipe_version}"
          Baseline = "logo, updates, ssh-hardening"
        }
        launch_permission {
          organization_arns = [local.org_arn]
        }
      }
    }
  }
}

resource "aws_imagebuilder_image_pipeline" "golden" {
  name                             = "lovely-golden-al2023"
  description                      = "Golden AMI for all Lovely accounts (CISO 11). Start: make golden-ami"
  image_recipe_arn                 = aws_imagebuilder_image_recipe.golden.arn
  infrastructure_configuration_arn = aws_imagebuilder_infrastructure_configuration.build.arn
  distribution_configuration_arn   = aws_imagebuilder_distribution_configuration.org.arn
  status                           = "ENABLED"

  image_tests_configuration {
    image_tests_enabled = true
    timeout_minutes     = 60
  }

  image_scanning_configuration {
    image_scanning_enabled = false # Inspector costs money; enable for production
  }
}
