module "deploy_role" {
  source = "../../modules/deploy-role"

  name         = var.name
  state_bucket = var.state_bucket
  state_key    = var.state_key

  trusted_principal_arn = var.trusted_principal_arn
}
