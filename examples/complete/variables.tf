variable "name" {
  type = string
}

variable "deploy_role_arn" {
  type = string
}

variable "service_boundary_arn" {
  type = string
}

variable "vpn_server_certificate_arn" {
  type = string
}

variable "workstation_ami" {
  type = string
}

variable "model_id" {
  type = string
}

variable "additional_model_ids" {
  type = set(string)
}

variable "users" {
  type = map(object({
    ssh_public_key = string
  }))
}
