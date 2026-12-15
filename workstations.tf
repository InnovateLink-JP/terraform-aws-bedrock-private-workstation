resource "aws_iam_role" "workstation" {
  for_each             = var.users
  name                 = "${var.name}-work-${each.key}"
  permissions_boundary = var.service_boundary_arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "bedrock" {
  for_each = var.users
  name     = "use-approved-bedrock-model"
  role     = aws_iam_role.workstation[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid       = "ProfilesViaWorkspaceEndpoint"
        Effect    = "Allow"
        Action    = local.invocation_actions
        Resource  = local.model_profile_arns
        Condition = { StringEquals = { "aws:SourceVpce" = aws_vpc_endpoint.bedrock.id } }
      },
      ], [
      # Cross-Region inference calls the foundation model in each destination Region; allow it only via the approved profile.
      for profile in data.aws_bedrock_inference_profile.model : {
        Effect    = "Allow"
        Action    = local.invocation_actions
        Resource  = [for model in profile.models : model.model_arn]
        Condition = { StringEquals = { "bedrock:InferenceProfileArn" = profile.inference_profile_arn } }
      }
    ])
  })
}

resource "aws_iam_instance_profile" "workstation" {
  for_each = var.users
  name     = aws_iam_role.workstation[each.key].name
  role     = aws_iam_role.workstation[each.key].name
}

resource "aws_ebs_volume" "workspace" {
  for_each          = var.users
  availability_zone = aws_subnet.private.availability_zone
  encrypted         = true
  size              = 20
  type              = "gp3"
  tags              = merge(local.tags, { Name = "${var.name}-work-${each.key}", WorkspaceOwner = each.key })

  # Kept separate from the instance so work survives instance replacement.
  lifecycle { prevent_destroy = true }
}

resource "aws_instance" "workstation" {
  for_each                    = var.users
  ami                         = var.workstation_ami
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.network["work"].id]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.workstation[each.key].name
  user_data_replace_on_change = true

  # Hop limit 1 keeps the instance role credentials out of reach of containers on the workstation.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    http_endpoint               = "enabled"
  }

  credit_specification { cpu_credits = "standard" }
  root_block_device {
    encrypted             = true
    volume_type           = "gp3"
    volume_size           = 16
    delete_on_termination = true
  }
  tags = merge(local.tags, { Name = "${var.name}-work-${each.key}", WorkspaceOwner = each.key })

  user_data = templatefile("${path.module}/templates/workstation.sh.tftpl", {
    public_key = base64encode(trimspace(each.value.ssh_public_key))
    volume_id  = replace(aws_ebs_volume.workspace[each.key].id, "-", "")
    region     = local.region
    model      = var.model_id
    vpc_cidr   = var.vpc_cidr
    smoke_test = var.smoke_test ? "yes" : "no"
    settings = base64encode(jsonencode({
      disableClaudeAiConnectors = true
      permissions = {
        disableBypassPermissionsMode = "disable"
        deny                         = ["WebFetch", "WebSearch"]
      }
      env = {
        AWS_REGION                                           = local.region
        CLAUDE_CODE_USE_BEDROCK                              = "1"
        ANTHROPIC_MODEL                                      = var.model_id
        ANTHROPIC_DEFAULT_OPUS_MODEL                         = var.model_id
        ANTHROPIC_DEFAULT_SONNET_MODEL                       = var.model_id
        ANTHROPIC_DEFAULT_HAIKU_MODEL                        = var.model_id
        DISABLE_UPDATES                                      = "1"
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC             = "1"
        CLAUDE_CODE_DISABLE_OFFICIAL_MARKETPLACE_AUTOINSTALL = "1"
        CLAUDE_CODE_DISABLE_MODEL_ACCESS_FALLBACK            = "1"
      }
    }))
  })

  depends_on = [
    aws_route_table_association.private,
    aws_vpc_security_group_ingress_rule.work_ssh,
    aws_vpc_security_group_egress_rule.work_bedrock,
    aws_vpc_security_group_ingress_rule.bedrock_work,
    aws_route53_resolver_firewall_rule_group_association.work,
    aws_route53_resolver_query_log_config_association.work,
    aws_flow_log.work,
    aws_iam_role_policy.bedrock,
  ]
}

resource "aws_volume_attachment" "workspace" {
  for_each    = aws_instance.workstation
  device_name = "/dev/sdf"
  instance_id = each.value.id
  volume_id   = aws_ebs_volume.workspace[each.key].id

  # The workspace filesystem is mounted; detaching from a running instance can lose unflushed writes.
  stop_instance_before_detaching = true
}
