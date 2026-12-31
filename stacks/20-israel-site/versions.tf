terraform {
  required_version = ">= 1.10.0"
  backend "s3" {} # partial config: ../../backend.hcl + key from Makefile
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "aws" {
  region              = "eu-central-1"
  allowed_account_ids = ["333333333333"] # R&D only: refuse to run against any other account
  default_tags {
    tags = {
      Project     = "Lovely"
      Stack       = "20-israel-site"
      ManagedBy   = "Terraform"
      Environment = "lab"
      Owner       = "network-team"
    }
  }
}
