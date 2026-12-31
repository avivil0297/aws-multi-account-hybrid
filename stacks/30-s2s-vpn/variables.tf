variable "state_bucket" {
  description = "Remote state bucket (Makefile exports TF_VAR_state_bucket from backend.hcl)"
  type        = string
}

variable "pan_asn" {
  description = "Israel site (PAN) BGP ASN - lab value"
  type        = number
  default     = 65200
}

variable "tunnel_inside_cidrs" {
  description = "Two /30s inside 169.254.0.0/16, outside AWS-reserved ranges"
  type        = list(string)
  default     = ["169.254.10.0/30", "169.254.11.0/30"]
  validation {
    condition     = length(var.tunnel_inside_cidrs) == 2 && alltrue([for c in var.tunnel_inside_cidrs : can(regex("^169\\.254\\.[0-9]+\\.[0-9]+/30$", c))])
    error_message = "Exactly two 169.254.x.x/30 CIDRs are required."
  }
}
