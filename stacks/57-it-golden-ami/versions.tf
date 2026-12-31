terraform {
  required_version = ">= 1.10.0"
  backend "s3" {} # partial config: ../../backend.hcl + key from Makefile
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

locals {
  tags = { Project = "Lovely", Stack = "57-it-golden-ami", ManagedBy = "Terraform", Environment = "lab", Owner = "it-team" }
}

# IT account (222222222222), reached from the R&D pipeline role (lovely-net profile), like 50 and 55.
provider "aws" {
  region              = "us-east-1"
  allowed_account_ids = ["222222222222"]
  assume_role {
    role_arn     = "arn:aws:iam::222222222222:role/lovely-network-tf"
    session_name = "terraform-57-it-golden-ami"
  }
  default_tags {
    tags = local.tags
  }
}
