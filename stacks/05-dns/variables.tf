variable "state_bucket" {
  description = "Injected by the Makefile (TF_VAR_state_bucket). Unused here, kept for a uniform interface."
  type        = string
  default     = ""
}

variable "zone_name" {
  description = "Subdomain delegated from example.com (management account) to the R&D account"
  type        = string
  default     = "rnd.example.com"
}

variable "delegation_done" {
  description = "true once the NS record for zone_name exists in the parent zone (done 2026-12-04). Only on a brand-new zone: apply with false first, delegate, then true."
  type        = bool
  default     = true
}
