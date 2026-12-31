variable "state_bucket" {
  description = "Injected by the Makefile (TF_VAR_state_bucket)"
  type        = string
}

variable "dr_image_tag" {
  description = "Image tag in ECR, injected by the Makefile (TF_VAR_dr_image_tag = scripts/dr-image.sh tag)"
  type        = string
}

variable "vpc_cidr" {
  description = "DR VPC. Not connected to the TGW: it only serves CloudFront through its ALB."
  type        = string
  default     = "10.11.0.0/24"
}

variable "desired_tasks" {
  description = "Fargate tasks, spread over 2 AZs (CISO 6)"
  type        = number
  default     = 2
}
