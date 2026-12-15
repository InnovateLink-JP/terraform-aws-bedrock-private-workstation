variable "name" {
  description = "Prefix of every resource name. Must match the name given to the bootstrap configuration."
  type        = string
}

variable "deploy_role_arn" {
  description = "ARN of the deployment role (deploy_role_arn output of the bootstrap configuration)."
  type        = string
}

variable "service_boundary_arn" {
  description = "ARN of the permissions boundary for the IAM roles the module creates (service_boundary_arn output of the bootstrap configuration)."
  type        = string
}

variable "vpn_server_certificate_arn" {
  description = "ACM ARN of the Client VPN server certificate. Its chain is also the root of trust for client certificates."
  type        = string
}

variable "workstation_ami" {
  description = "AMI with Claude Code installed, built with image/."
  type        = string
}

variable "model_id" {
  description = "Japan geographic Anthropic inference profile that Claude Code starts with."
  type        = string
}

variable "additional_model_ids" {
  description = "Japan geographic Anthropic inference profiles allowed in addition to model_id."
  type        = set(string)
}

variable "users" {
  description = "Workstation users keyed by a stable user ID, each with one OpenSSH Ed25519 public key."
  type = map(object({
    ssh_public_key = string
  }))
}
