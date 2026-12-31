variable "state_bucket" {
  description = "Injected by the Makefile (TF_VAR_state_bucket)"
  type        = string
}

variable "site_fqdn" {
  type    = string
  default = "lovely.rnd.example.com"
}

variable "origin_label" {
  description = "Origin name under the R&D zone; stack 70 points it at the ALB on every make wake"
  type        = string
  default     = "origin"
}

variable "waf_rate_limit" {
  description = "Requests per 5 minutes per client IP before WAF blocks it"
  type        = number
  default     = 1000
}
