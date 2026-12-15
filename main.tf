data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account = data.aws_caller_identity.current.account_id
  region  = data.aws_region.current.region
  # The deploy role manages instances, volumes, and security groups by this tag.
  tags = { Project = var.name }
}
