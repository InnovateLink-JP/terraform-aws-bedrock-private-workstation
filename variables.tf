variable "name" {
  description = "Prefix of every resource name. Must match the name given to modules/deploy-role when that module is used."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,23}$", var.name))
    error_message = "name must be 2-24 lowercase letters, digits, or hyphens and start with a letter or digit."
  }
}

variable "service_boundary_arn" {
  description = "Permissions boundary attached to the IAM roles this module creates. Use the service_boundary_arn output of modules/deploy-role."
  type        = string
  default     = null
}

variable "vpn_server_certificate_arn" {
  description = "ACM ARN of the Client VPN server certificate. Its chain is also the root of trust for client certificates."
  type        = string
}

variable "workstation_ami" {
  description = "AMI with Claude Code installed, built with image/."
  type        = string
}

variable "users" {
  description = "Workstation users keyed by a stable user ID, each with one OpenSSH Ed25519 public key."
  type = map(object({
    ssh_public_key = string
  }))

  validation {
    condition = alltrue([
      for id, user in var.users :
      can(regex("^[a-z0-9][a-z0-9-]{0,31}$", id)) &&
      can(regex("^ssh-ed25519 [A-Za-z0-9+/=]+( [^\\r\\n]+)?$", trimspace(user.ssh_public_key)))
    ])
    error_message = "Use a stable lowercase user ID and a single OpenSSH Ed25519 public key per user."
  }
  validation {
    condition = length(toset([
      for user in values(var.users) : try(split(" ", trimspace(user.ssh_public_key))[1], "")
    ])) == length(var.users)
    error_message = "An SSH public key must not be shared by multiple workstations."
  }
}

variable "model_id" {
  description = "Japan geographic Anthropic inference profile that Claude Code starts with."
  type        = string
  default     = "jp.anthropic.claude-haiku-5-5"

  validation {
    condition     = startswith(var.model_id, "jp.anthropic.")
    error_message = "Use a Japan geographic Anthropic inference profile."
  }
}

variable "additional_model_ids" {
  description = "Japan geographic Anthropic inference profiles allowed in addition to model_id."
  type        = set(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.additional_model_ids : startswith(id, "jp.anthropic.")])
    error_message = "Use Japan geographic Anthropic inference profiles."
  }
}

variable "availability_zone" {
  description = "Availability Zone of the private subnet."
  type        = string
  default     = "ap-northeast-1a"
}

variable "vpc_cidr" {
  description = "CIDR of the VPC and its single private subnet."
  type        = string
  default     = "10.83.40.0/24"
}

variable "vpn_client_cidr" {
  description = "CIDR assigned to Client VPN clients."
  type        = string
  default     = "10.253.240.0/22"
}

variable "instance_type" {
  description = "EC2 instance type of each workstation."
  type        = string
  default     = "t3.medium"
}

variable "retention_days" {
  description = "Retention of the CloudWatch Logs log groups."
  type        = number
  default     = 30
}

variable "smoke_test" {
  description = "Run the connectivity and inference checks on first boot."
  type        = bool
  default     = true
}
