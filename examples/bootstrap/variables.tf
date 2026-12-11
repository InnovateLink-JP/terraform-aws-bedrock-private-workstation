variable "name" {
  type = string
}

variable "state_bucket" {
  type = string
}

variable "state_key" {
  type    = string
  default = "workstations/terraform.tfstate"
}

variable "trusted_principal_arn" {
  type    = string
  default = null
}
