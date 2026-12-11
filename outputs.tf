output "workstations" {
  description = "Per user ID: instance_id, private_ip, volume_id, and ssh_user."
  value = {
    for id, instance in aws_instance.workstation : id => {
      instance_id = instance.id
      private_ip  = instance.private_ip
      volume_id   = aws_ebs_volume.workspace[id].id
      ssh_user    = "claude"
    }
  }
}

output "vpn_endpoint_id" {
  description = "ID of the Client VPN endpoint."
  value       = aws_ec2_client_vpn_endpoint.work.id
}

output "bedrock_vpc_endpoint_id" {
  description = "ID of the Bedrock Runtime interface VPC endpoint."
  value       = aws_vpc_endpoint.bedrock.id
}

output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.work.id
}

output "private_subnet_id" {
  description = "ID of the private subnet."
  value       = aws_subnet.private.id
}

output "audit_bucket" {
  description = "Name of the S3 bucket that receives CloudTrail logs."
  value       = aws_s3_bucket.audit.id
}

output "cloudtrail_name" {
  description = "Name of the CloudTrail trail."
  value       = aws_cloudtrail.audit.name
}

output "inference_profile" {
  description = "Inference profile that Claude Code starts with."
  value       = var.model_id
}
