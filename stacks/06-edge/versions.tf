terraform {
  required_version = ">= 1.10.0"
  backend "s3" {} # partial config: ../../backend.hcl + key from Makefile
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region              = "us-east-1" # CloudFront, its WAF (scope CLOUDFRONT) and its certificate live in us-east-1
  allowed_account_ids = ["333333333333"]
  default_tags {
    tags = { Project = "Lovely", Stack = "06-edge", ManagedBy = "Terraform", Environment = "lab", Owner = "rnd-team" }
  }
}
