data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account    = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
  audit_name = "${var.name}-audit-${local.account}-${local.region}"
  state_arn  = "arn:aws:s3:::${var.state_bucket}"
  roles      = "arn:aws:iam::${local.account}:role"
  logs       = "arn:aws:logs:${local.region}:${local.account}:log-group:/${var.name}"
  ec2        = "arn:aws:ec2:${local.region}:${local.account}"
  tagged     = { StringEquals = { "aws:ResourceTag/Project" = var.name } }
  tag_create = { StringEquals = { "aws:RequestTag/Project" = var.name } }
}

resource "aws_iam_policy" "service_boundary" {
  name = "${var.name}-service-boundary"
  lifecycle {
    precondition {
      condition     = local.region == "ap-northeast-1"
      error_message = "Only ap-northeast-1 is supported; the allowed models are Japan geographic inference profiles."
    }
  }
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream", "bedrock:CountTokens"]
        Resource  = "arn:aws:bedrock:${local.region}:${local.account}:inference-profile/jp.anthropic.*"
        Condition = { Null = { "aws:SourceVpce" = "false", "aws:Ec2InstanceSourceVpc" = "false" } }
      },
      # Cross-Region inference of the jp. profiles runs in Tokyo and Osaka.
      {
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream", "bedrock:CountTokens"]
        Resource = ["arn:aws:bedrock:ap-northeast-1::foundation-model/anthropic.*", "arn:aws:bedrock:ap-northeast-3::foundation-model/anthropic.*"]
        Condition = {
          Null       = { "aws:Ec2InstanceSourceVpc" = "false" }
          StringLike = { "bedrock:InferenceProfileArn" = "arn:aws:bedrock:${local.region}:${local.account}:inference-profile/jp.anthropic.*" }
        }
      },
      {
        Effect   = "Allow"
        Action   = ["logs:DescribeLogGroups"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
        Resource = ["${local.logs}/vpc", "${local.logs}/vpc:*"]
      },
    ]
  })
}

resource "aws_iam_role" "terraform" {
  name                 = "${var.name}-terraform"
  max_session_duration = 3600
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow", Principal = { AWS = coalesce(var.trusted_principal_arn, data.aws_caller_identity.current.arn) }, Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "deployment" {
  name = "deployment"
  role = aws_iam_role.terraform.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "InspectAWS"
        Effect = "Allow"
        Action = [
          "ec2:Describe*", "acm:DescribeCertificate", "bedrock:GetInferenceProfile",
          "logs:DescribeLogGroups", "logs:DescribeResourcePolicies", "logs:ListLogDeliveries",
          "route53resolver:List*", "cloudtrail:ListTrails", "cloudtrail:DescribeTrails"
        ]
        Resource = "*"
      },
      {
        Sid    = "RegionalNetwork"
        Effect = "Allow"
        Action = [
          "ec2:CreateVpc", "ec2:DeleteVpc", "ec2:ModifyVpcAttribute",
          "ec2:CreateSubnet", "ec2:DeleteSubnet", "ec2:ModifySubnetAttribute",
          "ec2:CreateRouteTable", "ec2:DeleteRouteTable", "ec2:AssociateRouteTable", "ec2:DisassociateRouteTable",
          "ec2:CreateVpcEndpoint", "ec2:ModifyVpcEndpoint", "ec2:DeleteVpcEndpoints",
          "ec2:CreateClientVpnEndpoint", "ec2:ModifyClientVpnEndpoint", "ec2:DeleteClientVpnEndpoint",
          "ec2:AssociateClientVpnTargetNetwork", "ec2:DisassociateClientVpnTargetNetwork",
          "ec2:ApplySecurityGroupsToClientVpnTargetNetwork", "ec2:AuthorizeClientVpnIngress",
          "ec2:RevokeClientVpnIngress", "ec2:CreateNetworkInterface", "ec2:DeleteNetworkInterface"
        ]
        Resource  = "*"
        Condition = { StringEquals = { "aws:RequestedRegion" = local.region } }
      },
      {
        Sid       = "RegionalFlowLogs"
        Effect    = "Allow"
        Action    = ["ec2:CreateFlowLogs", "ec2:DeleteFlowLogs"]
        Resource  = "*"
        Condition = { StringEquals = { "aws:RequestedRegion" = local.region } }
      },
      # Instances, volumes, and security groups are limited to resources carrying the Project tag that the workstation module sets.
      {
        Sid    = "ManageTaggedResources"
        Effect = "Allow"
        Action = [
          "ec2:TerminateInstances", "ec2:StartInstances", "ec2:StopInstances",
          "ec2:ModifyInstanceAttribute", "ec2:ModifyInstanceMetadataOptions", "ec2:AssociateIamInstanceProfile",
          "ec2:ReplaceIamInstanceProfileAssociation", "ec2:DisassociateIamInstanceProfile",
          "ec2:DeleteVolume", "ec2:AttachVolume", "ec2:DetachVolume", "ec2:ModifyVolume",
          "ec2:DeleteSecurityGroup", "ec2:AuthorizeSecurityGroupIngress", "ec2:AuthorizeSecurityGroupEgress",
          "ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress", "ec2:ModifySecurityGroupRules"
        ]
        Resource  = ["${local.ec2}:instance/*", "${local.ec2}:volume/*", "${local.ec2}:security-group/*"]
        Condition = local.tagged
      },
      {
        Sid    = "ManageSecurityGroupRules"
        Effect = "Allow"
        Action = [
          "ec2:AuthorizeSecurityGroupIngress", "ec2:AuthorizeSecurityGroupEgress", "ec2:RevokeSecurityGroupIngress",
          "ec2:RevokeSecurityGroupEgress", "ec2:ModifySecurityGroupRules"
        ]
        Resource = "${local.ec2}:security-group-rule/*"
      },
      {
        Sid       = "CreateTaggedResources"
        Effect    = "Allow"
        Action    = ["ec2:RunInstances", "ec2:CreateVolume", "ec2:CreateSecurityGroup"]
        Resource  = ["${local.ec2}:instance/*", "${local.ec2}:volume/*", "${local.ec2}:security-group/*"]
        Condition = local.tag_create
      },
      {
        Sid       = "LaunchIntoTaggedNetwork"
        Effect    = "Allow"
        Action    = ["ec2:RunInstances", "ec2:CreateSecurityGroup"]
        Resource  = ["${local.ec2}:subnet/*", "${local.ec2}:security-group/*", "${local.ec2}:vpc/*"]
        Condition = local.tagged
      },
      {
        Sid    = "LaunchResources"
        Effect = "Allow"
        Action = "ec2:RunInstances"
        Resource = [
          "arn:aws:ec2:${local.region}::image/*", "arn:aws:ec2:${local.region}::snapshot/*",
          "${local.ec2}:volume/*", "${local.ec2}:network-interface/*"
        ]
      },
      {
        Sid      = "TagWhenCreating"
        Effect   = "Allow"
        Action   = "ec2:CreateTags"
        Resource = "${local.ec2}:*/*"
        Condition = {
          StringEquals = {
            "ec2:CreateAction" = [
              "RunInstances", "CreateVolume", "CreateVpc", "CreateSubnet", "CreateRouteTable", "CreateSecurityGroup",
              "AuthorizeSecurityGroupIngress", "AuthorizeSecurityGroupEgress", "CreateVpcEndpoint",
              "CreateClientVpnEndpoint", "CreateFlowLogs"
            ]
          }
        }
      },
      {
        Sid       = "TagTaggedResources"
        Effect    = "Allow"
        Action    = ["ec2:CreateTags", "ec2:DeleteTags"]
        Resource  = "${local.ec2}:*/*"
        Condition = local.tagged
      },
      {
        Sid    = "LogDelivery"
        Effect = "Allow"
        Action = [
          "logs:CreateLogDelivery", "logs:GetLogDelivery", "logs:DeleteLogDelivery",
          "logs:UpdateLogDelivery", "logs:PutResourcePolicy", "logs:DeleteResourcePolicy"
        ]
        Resource  = "*"
        Condition = { StringEquals = { "aws:RequestedRegion" = local.region } }
      },
      {
        Sid    = "LogGroups"
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy", "logs:DeleteRetentionPolicy",
          "logs:TagResource", "logs:UntagResource", "logs:ListTagsForResource", "logs:ListTagsLogGroup",
          "logs:CreateLogStream", "logs:DescribeLogStreams", "logs:DeleteLogStream"
        ]
        Resource = ["${local.logs}/*", "${local.logs}/*:*"]
      },
      {
        Sid    = "RegionalDNS"
        Effect = "Allow"
        Action = [
          "route53resolver:CreateFirewallDomainList", "route53resolver:DeleteFirewallDomainList",
          "route53resolver:GetFirewallDomainList", "route53resolver:UpdateFirewallDomains",
          "route53resolver:CreateFirewallRuleGroup", "route53resolver:GetFirewallRuleGroup", "route53resolver:DeleteFirewallRuleGroup",
          "route53resolver:CreateFirewallRule", "route53resolver:GetFirewallRule",
          "route53resolver:UpdateFirewallRule", "route53resolver:DeleteFirewallRule",
          "route53resolver:AssociateFirewallRuleGroup", "route53resolver:DisassociateFirewallRuleGroup",
          "route53resolver:GetFirewallRuleGroupAssociation", "route53resolver:UpdateFirewallRuleGroupAssociation",
          "route53resolver:CreateResolverQueryLogConfig", "route53resolver:GetResolverQueryLogConfig",
          "route53resolver:DeleteResolverQueryLogConfig", "route53resolver:AssociateResolverQueryLogConfig",
          "route53resolver:GetResolverQueryLogConfigAssociation", "route53resolver:DisassociateResolverQueryLogConfig",
          "route53resolver:TagResource", "route53resolver:UntagResource"
        ]
        Resource  = "*"
        Condition = { StringEquals = { "aws:RequestedRegion" = local.region } }
      },
      {
        Sid    = "ProjectTrail"
        Effect = "Allow"
        Action = [
          "cloudtrail:CreateTrail", "cloudtrail:GetTrail", "cloudtrail:GetTrailStatus", "cloudtrail:UpdateTrail",
          "cloudtrail:DeleteTrail", "cloudtrail:StartLogging", "cloudtrail:StopLogging",
          "cloudtrail:ListTags", "cloudtrail:AddTags", "cloudtrail:RemoveTags",
          "cloudtrail:GetEventSelectors", "cloudtrail:PutEventSelectors", "cloudtrail:GetInsightSelectors"
        ]
        Resource = "arn:aws:cloudtrail:${local.region}:${local.account}:trail/${var.name}"
      },
      {
        Sid    = "AuditBucketConfig"
        Effect = "Allow"
        Action = [
          "s3:CreateBucket", "s3:DeleteBucket", "s3:ListBucket", "s3:GetBucket*", "s3:PutBucketTagging",
          "s3:PutBucketPublicAccessBlock", "s3:PutBucketVersioning", "s3:PutBucketPolicy", "s3:DeleteBucketPolicy", "s3:GetEncryptionConfiguration",
          "s3:PutEncryptionConfiguration", "s3:GetLifecycleConfiguration", "s3:GetAccelerateConfiguration", "s3:GetReplicationConfiguration"
        ]
        Resource = "arn:aws:s3:::${local.audit_name}"
      },
      {
        Sid      = "StateBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetBucketLocation"]
        Resource = local.state_arn
      },
      {
        Sid      = "StateObjects"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = ["${local.state_arn}/${var.state_key}", "${local.state_arn}/${var.state_key}.tflock"]
      },
      {
        Sid      = "StateUnlock"
        Effect   = "Allow"
        Action   = "s3:DeleteObject"
        Resource = "${local.state_arn}/${var.state_key}.tflock"
      },
      # The deployment role can create roles only under the boundary, so it cannot grant itself wider access.
      {
        Sid       = "CreateBoundedServiceRoles"
        Effect    = "Allow"
        Action    = "iam:CreateRole"
        Resource  = ["${local.roles}/${var.name}-work-*", "${local.roles}/${var.name}-flow-logs"]
        Condition = { StringEquals = { "iam:PermissionsBoundary" = aws_iam_policy.service_boundary.arn } }
      },
      {
        Sid    = "InspectServiceRoles"
        Effect = "Allow"
        Action = [
          "iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
          "iam:ListInstanceProfilesForRole", "iam:TagRole", "iam:UntagRole"
        ]
        Resource = ["${local.roles}/${var.name}-work-*", "${local.roles}/${var.name}-flow-logs"]
      },
      # Roles with the same name pattern that lack the boundary cannot be rewritten into wider access.
      {
        Sid    = "MaintainBoundedServiceRoles"
        Effect = "Allow"
        Action = [
          "iam:UpdateRole", "iam:DeleteRole", "iam:PutRolePolicy", "iam:DeleteRolePolicy"
        ]
        Resource  = ["${local.roles}/${var.name}-work-*", "${local.roles}/${var.name}-flow-logs"]
        Condition = { StringEquals = { "iam:PermissionsBoundary" = aws_iam_policy.service_boundary.arn } }
      },
      {
        Sid    = "WorkstationInstanceProfiles"
        Effect = "Allow"
        Action = [
          "iam:CreateInstanceProfile", "iam:GetInstanceProfile", "iam:DeleteInstanceProfile",
          "iam:AddRoleToInstanceProfile", "iam:RemoveRoleFromInstanceProfile",
          "iam:TagInstanceProfile", "iam:UntagInstanceProfile"
        ]
        Resource = "arn:aws:iam::${local.account}:instance-profile/${var.name}-work-*"
      },
      {
        Sid       = "PassWorkstationRoles"
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = "${local.roles}/${var.name}-work-*"
        Condition = { StringEquals = { "iam:PassedToService" = "ec2.amazonaws.com" } }
      },
      {
        Sid       = "PassFlowLogsRole"
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = "${local.roles}/${var.name}-flow-logs"
        Condition = { StringEquals = { "iam:PassedToService" = "vpc-flow-logs.amazonaws.com" } }
      },
      {
        Sid       = "NetworkServiceLinkedRoles"
        Effect    = "Allow"
        Action    = "iam:CreateServiceLinkedRole"
        Resource  = "arn:aws:iam::${local.account}:role/aws-service-role/*"
        Condition = { StringEquals = { "iam:AWSServiceName" = ["clientvpn.amazonaws.com", "route53resolver.amazonaws.com"] } }
      },
    ]
  })
}
