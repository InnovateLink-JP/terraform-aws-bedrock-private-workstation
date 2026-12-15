resource "aws_vpc" "work" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(local.tags, { Name = var.name })

  lifecycle {
    precondition {
      condition     = local.region == "ap-northeast-1"
      error_message = "Only ap-northeast-1 is supported; the allowed models are Japan geographic inference profiles."
    }
  }
}

resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.work.id
  cidr_block              = var.vpc_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = false
  tags                    = merge(local.tags, { Name = "${var.name}-private" })
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.work.id
  tags   = merge(local.tags, { Name = "${var.name}-local-only" })
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

resource "aws_security_group" "network" {
  for_each = {
    vpn     = "Client VPN network interface"
    work    = "Dedicated workstations"
    bedrock = "Bedrock Runtime endpoint"
  }
  name        = "${var.name}-${each.key}"
  description = each.value
  vpc_id      = aws_vpc.work.id
  tags        = local.tags
}

resource "aws_vpc_security_group_egress_rule" "vpn_ssh" {
  security_group_id            = aws_security_group.network["vpn"].id
  referenced_security_group_id = aws_security_group.network["work"].id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_vpc_security_group_ingress_rule" "work_ssh" {
  security_group_id            = aws_security_group.network["work"].id
  referenced_security_group_id = aws_security_group.network["vpn"].id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_vpc_security_group_egress_rule" "work_bedrock" {
  security_group_id            = aws_security_group.network["work"].id
  referenced_security_group_id = aws_security_group.network["bedrock"].id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_ingress_rule" "bedrock_work" {
  security_group_id            = aws_security_group.network["bedrock"].id
  referenced_security_group_id = aws_security_group.network["work"].id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_ec2_client_vpn_endpoint" "work" {
  description            = "Certificate-only VPN for dedicated Claude Code workstations"
  server_certificate_arn = var.vpn_server_certificate_arn
  client_cidr_block      = var.vpn_client_cidr
  vpc_id                 = aws_vpc.work.id
  security_group_ids     = [aws_security_group.network["vpn"].id]
  split_tunnel           = true
  transport_protocol     = "udp"
  session_timeout_hours  = 8
  self_service_portal    = "disabled"
  authentication_options {
    type                       = "certificate-authentication"
    root_certificate_chain_arn = var.vpn_server_certificate_arn
  }
  connection_log_options {
    enabled               = true
    cloudwatch_log_group  = aws_cloudwatch_log_group.audit["vpn"].name
    cloudwatch_log_stream = aws_cloudwatch_log_stream.vpn.name
  }
  tags = merge(local.tags, { Name = var.name })
}

resource "aws_ec2_client_vpn_network_association" "private" {
  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.work.id
  subnet_id              = aws_subnet.private.id
}

resource "aws_ec2_client_vpn_authorization_rule" "workspace" {
  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.work.id
  target_network_cidr    = aws_subnet.private.cidr_block
  authorize_all_groups   = true
  description            = "Authenticated certificate holders; SSH access is keyed per workstation."
  depends_on             = [aws_ec2_client_vpn_network_association.private]
}

data "aws_bedrock_inference_profile" "model" {
  for_each             = setunion(toset([var.model_id]), var.additional_model_ids)
  inference_profile_id = each.value
}

locals {
  model_profile_arns = [for profile in data.aws_bedrock_inference_profile.model : profile.inference_profile_arn]
  foundation_model_arns = distinct(flatten([
    for profile in data.aws_bedrock_inference_profile.model : [for model in profile.models : model.model_arn]
  ]))
  invocation_actions = [
    "bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream", "bedrock:CountTokens"
  ]
  bedrock_dns = "bedrock-runtime.${local.region}.amazonaws.com"
}

resource "aws_vpc_endpoint" "bedrock" {
  vpc_id              = aws_vpc.work.id
  service_name        = "com.amazonaws.${local.region}.bedrock-runtime"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.network["bedrock"].id]
  private_dns_enabled = true
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = local.invocation_actions
      Resource  = concat(local.model_profile_arns, local.foundation_model_arns)
      Condition = {
        ArnLike = { "aws:PrincipalArn" = "arn:aws:iam::${local.account}:role/${var.name}-work-*" }
      }
    }]
  })
}

resource "aws_route53_resolver_firewall_domain_list" "domains" {
  for_each = {
    bedrock = ["${local.bedrock_dns}."]
    other   = ["*."]
  }
  name    = "${var.name}-${each.key}"
  domains = each.value
}

resource "aws_route53_resolver_firewall_rule_group" "work" {
  name = var.name
}

resource "aws_route53_resolver_firewall_rule" "allow_bedrock" {
  name                    = "allow-bedrock-runtime"
  action                  = "ALLOW"
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.domains["bedrock"].id
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.work.id
  priority                = 100
}

resource "aws_route53_resolver_firewall_rule" "block_other" {
  name                    = "block-other-domains"
  action                  = "BLOCK"
  block_response          = "NXDOMAIN"
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.domains["other"].id
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.work.id
  priority                = 200
}

resource "aws_route53_resolver_firewall_rule_group_association" "work" {
  name                   = var.name
  firewall_rule_group_id = aws_route53_resolver_firewall_rule_group.work.id
  priority               = 200
  vpc_id                 = aws_vpc.work.id
  depends_on = [
    aws_route53_resolver_firewall_rule.allow_bedrock,
    aws_route53_resolver_firewall_rule.block_other,
  ]
}
