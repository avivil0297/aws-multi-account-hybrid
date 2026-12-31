variable "state_bucket" {
  description = "Injected by the Makefile (TF_VAR_state_bucket)"
  type        = string
}

# Image Builder components and recipes are IMMUTABLE versions: after changing the component
# (logo, hardening) bump component_version; after changing the recipe bump recipe_version.
variable "component_version" {
  type    = string
  default = "1.0.0"
}

variable "recipe_version" {
  type    = string
  default = "1.0.0"
}

variable "distribution_regions" {
  description = "Where the golden AMI is copied and shared with the organization (R&D runs EC2 in both)"
  type        = list(string)
  default     = ["us-east-1", "eu-central-1"]
}
