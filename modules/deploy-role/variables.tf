variable "name" {
  description = "Prefix of the resource names. Must match the name given to the workstation module."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,23}$", var.name))
    error_message = "name must be 2-24 lowercase letters, digits, or hyphens and start with a letter or digit."
  }
}

variable "state_bucket" {
  description = "Name of the existing S3 bucket that holds the workstation module's Terraform state."
  type        = string
}

variable "state_key" {
  description = "Object key of the workstation module's Terraform state in state_bucket."
  type        = string
}

variable "trusted_principal_arn" {
  description = "IAM principal allowed to assume the deployment role. Defaults to the caller that applies this module."
  type        = string
  default     = null
}
