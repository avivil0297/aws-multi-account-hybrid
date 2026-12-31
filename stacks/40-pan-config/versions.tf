terraform {
  required_version = ">= 1.10.0"
  backend "s3" {}
  required_providers {
    panos = {
      source  = "PaloAltoNetworks/panos"
      version = "~> 1.11" # v1 schema. v2 is a full rewrite with different resources.
    }
  }
}

# api_key comes from the PANOS_API_KEY env var (Makefile reads it from Secrets Manager).
# verify_certificate=false: the firewall uses its factory self-signed cert.
# Phase 2: install a trusted cert on the management plane and flip this to true.
# Reaches the firewall through the EICE tunnel opened by `make tunnel` (no public inbound).
provider "panos" {
  hostname           = var.pan_api_host
  port               = var.pan_api_port
  verify_certificate = false
  timeout            = 60
}
