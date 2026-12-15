module "workstations" {
  source = "../.."

  name                       = var.name
  service_boundary_arn       = var.service_boundary_arn
  vpn_server_certificate_arn = var.vpn_server_certificate_arn
  workstation_ami            = var.workstation_ami
  model_id                   = var.model_id
  additional_model_ids       = var.additional_model_ids
  users                      = var.users
}
