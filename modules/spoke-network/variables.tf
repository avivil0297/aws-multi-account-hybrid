variable "name" {
  description = "Short account name used in resource names (it, devops)"
  type        = string
}

variable "use1_cidr" {
  description = "us-east-1 spoke VPC (/22): two /24 private subnets (= one /23 segment, 502 usable) + TGW subnets"
  type        = string
}

variable "eu_cidr" {
  description = "eu-central-1 VPC (network 4: one VPC per region). No workloads yet, no egress."
  type        = string
}

variable "tgw_id" {
  description = "Hub TGW in the R&D account, shared through RAM"
  type        = string
}

variable "onprem_cidrs" {
  type    = list(string)
  default = ["172.16.0.0/16"]
}

variable "enable_test_instance" {
  type    = bool
  default = true
}

variable "test_ami_id" {
  description = "Override only. Empty = the newest golden AMI from IT (CISO 11)"
  type        = string
  default     = ""
}

variable "ssh_public_key" {
  description = "CISO 7: public key of this OU's key pair (keys/lovely-<name>.pub)"
  type        = string
}

variable "internal_zone_id" {
  description = "CISO 10: private zone lovely.internal (R&D, stack 10). null = no association"
  type        = string
  default     = null
}

variable "test_instance_type" {
  type    = string
  default = "t3.micro"
}
