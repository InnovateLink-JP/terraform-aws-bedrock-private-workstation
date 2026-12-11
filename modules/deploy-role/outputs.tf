output "deploy_role_arn" {
  description = "ARN of the role that applies the workstation module."
  value       = aws_iam_role.terraform.arn
}

output "service_boundary_arn" {
  description = "ARN of the permissions boundary for the roles the workstation module creates."
  value       = aws_iam_policy.service_boundary.arn
}
