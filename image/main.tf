terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "region" {
  description = "Region where the temporary image builder runs."
  type        = string
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project   = "bedrock-private-workstation"
      Component = "temporary-image-builder"
    }
  }
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "state"
    values = ["available"]
  }
}

resource "aws_vpc" "build" {
  cidr_block           = "10.244.16.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true
}

resource "aws_subnet" "build" {
  vpc_id     = aws_vpc.build.id
  cidr_block = "10.244.16.0/27"
}

resource "aws_internet_gateway" "build" {
  vpc_id = aws_vpc.build.id
}

resource "aws_route_table" "build" {
  vpc_id = aws_vpc.build.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.build.id
  }
}

resource "aws_route_table_association" "build" {
  subnet_id      = aws_subnet.build.id
  route_table_id = aws_route_table.build.id
}

resource "aws_security_group" "build" {
  name_prefix = "bedrock-private-workstation-build-"
  description = "Temporary image builder outbound only"
  vpc_id      = aws_vpc.build.id
}

resource "aws_vpc_security_group_egress_rule" "web" {
  for_each          = toset(["80", "443"])
  security_group_id = aws_security_group.build.id
  ip_protocol       = "tcp"
  from_port         = tonumber(each.key)
  to_port           = tonumber(each.key)
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "build" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.small"
  subnet_id                   = aws_subnet.build.id
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.build.id]
  user_data                   = file("${path.module}/install.sh")
  user_data_replace_on_change = true
  depends_on                  = [aws_route_table_association.build, aws_vpc_security_group_egress_rule.web]

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    encrypted             = true
    volume_type           = "gp3"
    volume_size           = 16
    delete_on_termination = true
  }
  tags = { Name = "bedrock-private-workstation-image-builder" }
}

output "builder_instance_id" {
  value = aws_instance.build.id
}

output "base_ami" {
  value = data.aws_ami.ubuntu.id
}
