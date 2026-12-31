terraform {
  required_version = ">= 1.10.0"
  backend "s3" {} # partial config: ../../backend.hcl + key from Makefile
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

locals {
  tags = { Project = "Lovely", Stack = "60-devops-network", ManagedBy = "Terraform", Environment = "lab", Owner = "network-team" }
}

# DevOps account (444444444444), reached from the R&D pipeline role (lovely-net profile):
# lovely-network-tf (R&D) -> lovely-network-tf (DevOps), created by the StackSet lovely-network-deployer.
provider "aws" {
  alias               = "use1"
  region              = "us-east-1"
  allowed_account_ids = ["444444444444"]
  assume_role {
    role_arn     = "arn:aws:iam::444444444444:role/lovely-network-tf"
    session_name = "terraform-60-devops-network"
  }
  default_tags {
    tags = local.tags
  }
}

provider "aws" {
  alias               = "eu"
  region              = "eu-central-1"
  allowed_account_ids = ["444444444444"]
  assume_role {
    role_arn     = "arn:aws:iam::444444444444:role/lovely-network-tf"
    session_name = "terraform-60-devops-network"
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
