# =============================================================================
# TerraForge Blueprint: ml-training
# Aggregated Outputs from All Composites and Inline Resources
# =============================================================================

# -----------------------------------------------------------------------------
# VPC Outputs
# -----------------------------------------------------------------------------
output "vpc_id" {
  description = "The VPC ID"
  value       = module.vpc.vpc_id
}

output "private_subnet_ids" {
  description = "List of private subnet IDs"
  value       = module.vpc.private_subnet_ids
}

# -----------------------------------------------------------------------------
# S3 Data Lake Outputs
# -----------------------------------------------------------------------------
output "data_lake_bucket_name" {
  description = "The S3 data lake bucket name"
  value       = module.data_lake.bucket_name
}

output "data_lake_bucket_arn" {
  description = "The S3 data lake bucket ARN"
  value       = module.data_lake.bucket_arn
}

# -----------------------------------------------------------------------------
# SageMaker Outputs
# -----------------------------------------------------------------------------
output "sagemaker_role_arn" {
  description = "The SageMaker execution role ARN"
  value       = aws_iam_role.sagemaker.arn
}

output "notebook_instance_name" {
  description = "The SageMaker notebook instance name"
  value       = aws_sagemaker_notebook_instance.this.name
}

output "notebook_instance_url" {
  description = "The URL to access the SageMaker notebook"
  value       = "https://${aws_sagemaker_notebook_instance.this.name}.notebook.${var.context.region}.sagemaker.aws"
}

output "endpoint_name" {
  description = "The SageMaker endpoint name (null if endpoint not deployed)"
  value       = local.deploy_endpoint ? aws_sagemaker_endpoint.this[0].name : null
}

output "endpoint_arn" {
  description = "The SageMaker endpoint ARN (null if endpoint not deployed)"
  value       = local.deploy_endpoint ? aws_sagemaker_endpoint.this[0].arn : null
}

output "endpoint_config_name" {
  description = "The SageMaker endpoint configuration name (null if endpoint not deployed)"
  value       = local.deploy_endpoint ? aws_sagemaker_endpoint_configuration.this[0].name : null
}

# -----------------------------------------------------------------------------
# EFS Outputs
# -----------------------------------------------------------------------------
output "efs_file_system_id" {
  description = "The EFS file system ID (null if EFS not deployed)"
  value       = local.deploy_efs ? aws_efs_file_system.this[0].id : null
}

output "efs_file_system_arn" {
  description = "The EFS file system ARN (null if EFS not deployed)"
  value       = local.deploy_efs ? aws_efs_file_system.this[0].arn : null
}

output "efs_mount_target_ids" {
  description = "Map of subnet ID to EFS mount target ID"
  value       = { for k, v in aws_efs_mount_target.this : k => v.id }
}

output "efs_dns_name" {
  description = "The EFS DNS name for mounting (null if EFS not deployed)"
  value       = local.deploy_efs ? aws_efs_file_system.this[0].dns_name : null
}

# -----------------------------------------------------------------------------
# Security Group Outputs
# -----------------------------------------------------------------------------
output "sagemaker_security_group_id" {
  description = "The security group ID for SageMaker resources"
  value       = aws_security_group.sagemaker.id
}

# -----------------------------------------------------------------------------
# Addon Outputs
# -----------------------------------------------------------------------------
output "addon_outputs" {
  description = "Aggregated outputs from all enabled addons"
  value = {
    monitoring = try(module.addon_monitoring[0].outputs, null)
    alerting   = try(module.addon_alerting[0].outputs, null)
    backup     = try(module.addon_backup[0].outputs, null)
  }
}

# -----------------------------------------------------------------------------
# Blueprint Summary
# -----------------------------------------------------------------------------
output "blueprint_summary" {
  description = "Summary of the deployed blueprint configuration"
  value = {
    blueprint          = "ml-training"
    size_profile       = var.resolved_sizes.profile
    notebook_type      = local.notebook_instance_type
    training_type      = local.training_instance_type
    endpoint_deployed  = local.deploy_endpoint
    efs_deployed       = local.deploy_efs
    environment        = var.context.environment
    addons             = keys(var.enabled_addons)
  }
}
