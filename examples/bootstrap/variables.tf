variable "name" {
  description = "Prefix of every resource name. Pass the same value to the workstation module."
  type        = string
}

variable "state_bucket" {
  description = "Name of the existing S3 bucket that holds the workstation module's Terraform state."
  type        = string
}

variable "state_key" {
  description = "Object key of the workstation module's Terraform state in state_bucket."
  type        = string
  default     = "workstations/terraform.tfstate"
}

variable "trusted_principal_arn" {
  description = "IAM principal allowed to assume the deployment role. Defaults to the caller that applies this configuration."
  type        = string
  default     = null
}
