# =============================================================================
# TerraForge Composite Module: vpc-standard
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    vpc_id              = aws_vpc.this[0].id
    internet_gateway_id = aws_internet_gateway.this[0].id
    public_subnet_ids   = aws_subnet.public[*].id
    private_subnet_ids  = aws_subnet.private[*].id
    nat_gateway_ids     = aws_nat_gateway.this[*].id
    public_route_table  = aws_route_table.public[0].id
    private_route_tables = aws_route_table.private[*].id
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    vpc_arn            = aws_vpc.this[0].arn
    flow_log_group_arn = var.vpc_config.enable_flow_logs ? aws_cloudwatch_log_group.flow_log[0].arn : null
  } : {}
}

output "endpoints" {
  description = "Map of endpoints (not applicable for VPC module)."
  value       = {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module        = "terrforge/composites/vpc-standard"
    version       = "1.0.0"
    enabled       = var.feature_flags.enabled
    az_count      = var.feature_flags.enabled ? local.az_count : 0
    nat_gateway_count = var.feature_flags.enabled ? local.nat_gateway_count : 0
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "vpc_id" {
  description = "The ID of the VPC."
  value       = var.feature_flags.enabled ? aws_vpc.this[0].id : null
}

output "public_subnet_ids" {
  description = "List of public subnet IDs."
  value       = var.feature_flags.enabled ? aws_subnet.public[*].id : []
}

output "private_subnet_ids" {
  description = "List of private subnet IDs."
  value       = var.feature_flags.enabled ? aws_subnet.private[*].id : []
}

output "nat_gateway_ids" {
  description = "List of NAT gateway IDs."
  value       = var.feature_flags.enabled ? aws_nat_gateway.this[*].id : []
}

output "route_table_ids" {
  description = "Map of route table IDs (public and private)."
  value = var.feature_flags.enabled ? {
    public  = aws_route_table.public[0].id
    private = aws_route_table.private[*].id
  } : {}
}
