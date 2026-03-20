# =============================================================================
# TerraForge Blueprint: data-pipeline
# Aggregated Outputs from All Composites and Inline Resources
# =============================================================================

# -----------------------------------------------------------------------------
# VPC Outputs
# -----------------------------------------------------------------------------
output "vpc_id" {
  description = "The VPC ID (null if not deployed in VPC)"
  value       = local.deploy_in_vpc ? module.vpc[0].vpc_id : null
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

output "data_lake_bucket_id" {
  description = "The S3 data lake bucket ID"
  value       = module.data_lake.bucket_id
}

output "athena_results_bucket_name" {
  description = "The S3 bucket for Athena query results"
  value       = aws_s3_bucket.athena_results.id
}

# -----------------------------------------------------------------------------
# Glue Outputs
# -----------------------------------------------------------------------------
output "glue_role_arn" {
  description = "The IAM role ARN used by Glue jobs and crawlers"
  value       = aws_iam_role.glue.arn
}

output "glue_job_names" {
  description = "Map of job key to Glue job name"
  value       = { for k, v in aws_glue_job.jobs : k => v.name }
}

output "glue_job_arns" {
  description = "Map of job key to Glue job ARN"
  value       = { for k, v in aws_glue_job.jobs : k => v.arn }
}

output "glue_crawler_names" {
  description = "Map of crawler key to Glue crawler name"
  value       = { for k, v in aws_glue_crawler.crawlers : k => v.name }
}

output "glue_catalog_database_names" {
  description = "Map of database key to Glue catalog database name"
  value = merge(
    { default = aws_glue_catalog_database.default.name },
    { for k, v in aws_glue_catalog_database.databases : k => v.name }
  )
}

# -----------------------------------------------------------------------------
# Athena Outputs
# -----------------------------------------------------------------------------
output "athena_workgroup_name" {
  description = "The Athena workgroup name"
  value       = aws_athena_workgroup.this.name
}

output "athena_workgroup_id" {
  description = "The Athena workgroup ID"
  value       = aws_athena_workgroup.this.id
}

# -----------------------------------------------------------------------------
# Kinesis Outputs
# -----------------------------------------------------------------------------
output "kinesis_stream_names" {
  description = "Map of stream key to Kinesis stream name"
  value       = { for k, v in aws_kinesis_stream.streams : k => v.name }
}

output "kinesis_stream_arns" {
  description = "Map of stream key to Kinesis stream ARN"
  value       = { for k, v in aws_kinesis_stream.streams : k => v.arn }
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
    blueprint        = "data-pipeline"
    size_profile     = var.resolved_sizes.profile
    glue_job_count   = length(try(var.blueprint_config.processing_config.jobs, {}))
    crawler_count    = length(try(var.blueprint_config.processing_config.crawlers, {}))
    kinesis_streams  = length(try(var.blueprint_config.data_sources.kinesis_streams, {}))
    vpc_deployed     = local.deploy_in_vpc
    environment      = var.context.environment
    addons           = keys(var.enabled_addons)
  }
}
