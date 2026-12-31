terraform {
  required_version = ">= 1.10.0"
  backend "s3" {} # partial config: ../../backend.hcl + key from Makefile
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region              = "eu-central-1"   # next to the DR site that pulls from it
  allowed_account_ids = ["333333333333"] # R&D only
  default_tags {
    tags = { Project = "Lovely", Stack = "07-registry", ManagedBy = "Terraform", Environment = "lab", Owner = "rnd-team" }
  }
}
