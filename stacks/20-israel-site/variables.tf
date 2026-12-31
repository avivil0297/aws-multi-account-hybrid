variable "vpc_cidr" {
  description = "Israel site address space (must not overlap any AWS VPC)"
  type        = string
  default     = "172.16.0.0/16"
}

variable "az" {
  type    = string
  default = "eu-central-1a"
}

variable "aws_cidrs" {
  description = "AWS-side prefixes allowed to reach the site workloads"
  type        = list(string)
  default     = ["10.0.0.0/8"]
}

variable "admin_cidrs" {
  description = "Break-glass only: public IPs (/32) allowed DIRECTLY to PAN management on 22/443. Normal access is the EICE tunnel (make gui), so keep this empty. Never 0.0.0.0/0."
  type        = list(string)
  default     = []
  validation {
    condition     = !contains(var.admin_cidrs, "0.0.0.0/0")
    error_message = "admin_cidrs must be explicit /32s (or empty), never 0.0.0.0/0."
  }
}

variable "pan_ami_id" {
  description = "VM-Series AMI ID in eu-central-1 (from the Marketplace subscription page). Must match pan_license_mode and be allow-listed in both SCPs."
  type        = string
  validation {
    condition     = can(regex("^ami-[0-9a-f]{8,17}$", var.pan_ami_id))
    error_message = "pan_ami_id must look like ami-xxxxxxxx."
  }
}

variable "pan_license_mode" {
  description = "payg = Marketplace hourly license (no auth code, destroy/rebuild freely). byol = shared auth code (day0 fetches it; never destroy without deactivation)."
  type        = string
  default     = "byol"
  validation {
    condition     = contains(["payg", "byol"], var.pan_license_mode)
    error_message = "pan_license_mode must be payg or byol."
  }
}

variable "pan_instance_type" {
  type    = string
  default = "m5.xlarge" # lab sizing; check the VM-Series supported list before changing
}

variable "pan_ssh_public_key" {
  description = "RSA public key (ssh-rsa ...) for the PAN admin user"
  type        = string
}

variable "pan_imds_tokens" {
  description = "IMDSv2 'required' is best practice. Set 'optional' only if the PAN-OS version fails to boot with it."
  type        = string
  default     = "required"
}

variable "pan_running" {
  type    = bool
  default = true
}

variable "protect_firewall" {
  description = "EC2 termination protection. The Makefile sets false before `make down`."
  type        = bool
  default     = true
}

variable "enable_test_instance" {
  type    = bool
  default = true
}

variable "test_ami_id" {
  type    = string
  default = ""
}

variable "test_instance_type" {
  type    = string
  default = "t3.micro"
}

variable "state_bucket" {
  type    = string
  default = ""
}
