variable "state_bucket" {
  description = "Injected by the Makefile (TF_VAR_state_bucket)"
  type        = string
}

variable "aurora_min_acu" {
  description = "Serverless v2 minimum capacity per instance (1 ACU ~ 2 GiB RAM)"
  type        = number
  default     = 0.5
}

variable "aurora_max_acu" {
  type    = number
  default = 2
}

variable "db_name" {
  description = "Database the app creates its tables in (players, games, plays, saves)"
  type        = string
  default     = "retro"
}

variable "db_username" {
  description = "Master user name. The password is generated and rotated by RDS in Secrets Manager (never in code)."
  type        = string
  default     = "lovelyadmin"
}

variable "web_ami_id" {
  description = "Override only. Empty = the newest golden AMI from IT (CISO 11)"
  type        = string
  default     = ""
}

variable "web_instance_type" {
  type    = string
  default = "t3.small" # 2 GiB: nginx + Node.js + npm ci at boot
}
