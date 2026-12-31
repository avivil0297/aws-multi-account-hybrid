terraform {
  required_version = ">= 1.10.0"
  backend "s3" {} # partial config: ../../backend.hcl + key from Makefile
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

locals {
  tags = { Project = "Lovely", Stack = "50-it-network", ManagedBy = "Terraform", Environment = "lab", Owner = "network-team" }
}

# IT account (222222222222), reached from the R&D pipeline role (lovely-net profile):
# lovely-network-tf (R&D) -> lovely-network-tf (IT), created by the StackSet lovely-network-deployer.
provider "aws" {
  alias               = "use1"
  region              = "us-east-1"
  allowed_account_ids = ["222222222222"]
  assume_role {
    role_arn     = "arn:aws:iam::222222222222:role/lovely-network-tf"
    session_name = "terraform-50-it-network"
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
    role_arn     = "arn:aws:iam::222222222222:role/lovely-network-tf"
    session_name = "terraform-50-it-network"
  }
  default_tags {
    tags = local.tags
  }
}

# R&D (network account): accepts the TGW attachment.
provider "aws" {
  alias               = "hub"
  region              = "us-east-1"
  allowed_account_ids = ["333333333333"]
  default_tags {
    tags = local.tags
  }
}
