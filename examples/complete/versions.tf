terraform {
  required_version = ">= 1.10"
  backend "s3" {}
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "ap-northeast-1"
  assume_role {
    role_arn     = var.deploy_role_arn
    session_name = "claude-terraform"
  }
  default_tags {
    tags = { Project = var.name }
  }
}
