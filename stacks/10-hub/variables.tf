variable "tgw_asn" {
  description = "Amazon-side BGP ASN of the TGW (private range)"
  type        = number
  default     = 64512
}

variable "wordpress_vpc_cidr" {
  description = "R&D test segment (network 5: up to 1,000 instances). /21 = 2 x /23 private (1,014 usable) + reserved + TGW."
  type        = string
  default     = "10.10.0.0/21"
}

variable "egress_vpc_cidr" {
  description = "Central egress VPC (network 10): NAT gateways for every private spoke, reached through the TGW"
  type        = string
  default     = "10.100.0.0/24"
}

variable "onprem_cidrs" {
  description = "Israel site prefixes reachable over the S2S VPN"
  type        = list(string)
  default     = ["172.16.0.0/16"]
}

variable "enable_test_instance" {
  type    = bool
  default = true
}

variable "test_ami_id" {
  description = "Override only. Empty = the newest golden AMI from IT (CISO 11)"
  type        = string
  default     = ""
  validation {
    condition     = var.test_ami_id == "" || can(regex("^ami-[0-9a-f]{8,17}$", var.test_ami_id))
    error_message = "test_ami_id must look like ami-xxxxxxxx."
  }
}

variable "test_instance_type" {
  type    = string
  default = "t3.micro"
}

variable "state_bucket" {
  description = "Injected by the Makefile (TF_VAR_state_bucket). Unused here, kept for a uniform interface."
  type        = string
  default     = ""
}

variable "tgw_share_ou_arns" {
  description = "OUs that may attach VPCs to the hub TGW (IT, DevOps)"
  type        = list(string)
  default = [
    "arn:aws:organizations::111111111111:ou/o-exampleorg1/ou-exmp-it111111", # IT
    "arn:aws:organizations::111111111111:ou/o-exampleorg1/ou-exmp-devops11", # DevOps
  ]
}
