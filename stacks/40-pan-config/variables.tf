variable "state_bucket" {
  type = string
}

variable "aws_cidrs" {
  description = "AWS-side prefixes allowed across the VPN (scoped, not 'any')"
  type        = list(string)
  default     = ["10.0.0.0/8"]
}

variable "pan_api_host" {
  description = "Local end of the EICE tunnel to the PAN management interface (make tunnel)"
  type        = string
  default     = "127.0.0.1"
}

variable "pan_api_port" {
  type    = number
  default = 8443
}
