terraform {
  required_version = ">= 1.10.0"
  backend "s3" {} # partial config: ../../backend.hcl + key from Makefile
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region              = "us-east-1" # ACM for CloudFront must be in us-east-1; the same cert serves the ALB
  allowed_account_ids = ["333333333333"]
  default_tags {
    tags = { Project = "Lovely", Stack = "05-dns", ManagedBy = "Terraform", Environment = "lab", Owner = "network-team" }
  }
}

# The DR ALB lives in eu-central-1, and an ALB can only use an ACM certificate from its own
# region: a second certificate for the same names, requested there.
provider "aws" {
  alias               = "eu"
  region              = "eu-central-1"
  allowed_account_ids = ["333333333333"]
  default_tags {
    tags = { Project = "Lovely", Stack = "05-dns", ManagedBy = "Terraform", Environment = "lab", Owner = "network-team" }
  }
}
