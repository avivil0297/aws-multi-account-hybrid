terraform {
  required_version = ">= 1.10.0"
  backend "s3" {} # partial config: ../../backend.hcl + key from Makefile
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

locals {
  tags = { Project = "Lovely", Stack = "55-it-storage", ManagedBy = "Terraform", Environment = "lab", Owner = "it-team" }
  it_role = {
    role_arn     = "arn:aws:iam::222222222222:role/lovely-network-tf"
    session_name = "terraform-55-it-storage"
  }
}

# IT account (222222222222), reached from the R&D pipeline role (lovely-net profile), like stack 50.
# Main bucket: us-east-1. Two-way replica: eu-central-1. Vault (DR copy + 10-day lock): us-east-2.
provider "aws" {
  region              = "us-east-1"
  allowed_account_ids = ["222222222222"]
  assume_role {
    role_arn     = local.it_role.role_arn
    session_name = local.it_role.session_name
  }
  default_tags {
    tags = local.tags
  }
}

provider "aws" {
  alias               = "eu"
  region              = "eu-central-1"
  allowed_account_ids = ["222222222222"]
  assume_role {
    role_arn     = local.it_role.role_arn
    session_name = local.it_role.session_name
  }
  default_tags {
    tags = local.tags
  }
}

provider "aws" {
  alias               = "use2"
  region              = "us-east-2"
  allowed_account_ids = ["222222222222"]
  assume_role {
    role_arn     = local.it_role.role_arn
    session_name = local.it_role.session_name
  }
  default_tags {
    tags = local.tags
  }
}
