# =============================================================================
# TerraForge Blueprint: three-tier-web
# Aggregated Outputs from All Composites
# =============================================================================

# -----------------------------------------------------------------------------
# VPC Outputs
# -----------------------------------------------------------------------------
output "vpc_id" {
  description = "The ID of the VPC"
  value       = module.vpc.vpc_id
}

output "vpc_cidr_block" {
  description = "The CIDR block of the VPC"
  value       = module.vpc.vpc_cidr_block
}

output "public_subnet_ids" {
  description = "List of public subnet IDs"
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "List of private subnet IDs"
  value       = module.vpc.private_subnet_ids
}

output "database_subnet_ids" {
  description = "List of database subnet IDs"
  value       = module.vpc.database_subnet_ids
}

# -----------------------------------------------------------------------------
# Compute Outputs (ECS Fargate)
# -----------------------------------------------------------------------------
output "ecs_cluster_id" {
  description = "The ECS cluster ID (null if using EKS)"
  value       = local.use_ecs ? module.ecs[0].cluster_id : null
}

output "ecs_cluster_name" {
  description = "The ECS cluster name (null if using EKS)"
  value       = local.use_ecs ? module.ecs[0].cluster_name : null
}

output "ecs_service_name" {
  description = "The ECS service name (null if using EKS)"
  value       = local.use_ecs ? module.ecs[0].service_name : null
}

output "alb_dns_name" {
  description = "The DNS name of the Application Load Balancer"
  value       = local.use_ecs ? module.ecs[0].alb_dns_name : module.eks[0].ingress_dns_name
}

output "alb_zone_id" {
  description = "The hosted zone ID of the ALB"
  value       = local.use_ecs ? module.ecs[0].alb_zone_id : null
}

# -----------------------------------------------------------------------------
# Compute Outputs (EKS)
# -----------------------------------------------------------------------------
output "eks_cluster_id" {
  description = "The EKS cluster ID (null if using ECS)"
  value       = local.use_eks ? module.eks[0].cluster_id : null
}

output "eks_cluster_endpoint" {
  description = "The EKS cluster API endpoint (null if using ECS)"
  value       = local.use_eks ? module.eks[0].cluster_endpoint : null
}

output "eks_cluster_certificate_authority" {
  description = "The EKS cluster CA certificate (null if using ECS)"
  value       = local.use_eks ? module.eks[0].cluster_certificate_authority : null
}

# -----------------------------------------------------------------------------
# Database Outputs
# -----------------------------------------------------------------------------
output "database_cluster_endpoint" {
  description = "The Aurora cluster writer endpoint"
  value       = module.database.cluster_endpoint
}

output "database_reader_endpoint" {
  description = "The Aurora cluster reader endpoint"
  value       = module.database.reader_endpoint
}

output "database_cluster_id" {
  description = "The Aurora cluster identifier"
  value       = module.database.cluster_id
}

output "database_port" {
  description = "The database port"
  value       = module.database.port
}

output "database_name" {
  description = "The database name"
  value       = module.database.database_name
}

output "database_master_secret_arn" {
  description = "ARN of the Secrets Manager secret for the master password"
  value       = module.database.master_secret_arn
}

# -----------------------------------------------------------------------------
# CDN Outputs
# -----------------------------------------------------------------------------
output "cdn_distribution_id" {
  description = "The CloudFront distribution ID (null if CDN disabled)"
  value       = var.blueprint_config.cdn.enabled ? module.cdn[0].distribution_id : null
}

output "cdn_distribution_domain" {
  description = "The CloudFront distribution domain name (null if CDN disabled)"
  value       = var.blueprint_config.cdn.enabled ? module.cdn[0].distribution_domain_name : null
}

output "cdn_distribution_arn" {
  description = "The CloudFront distribution ARN (null if CDN disabled)"
  value       = var.blueprint_config.cdn.enabled ? module.cdn[0].distribution_arn : null
}

# -----------------------------------------------------------------------------
# Addon Outputs
# -----------------------------------------------------------------------------
output "addon_outputs" {
  description = "Aggregated outputs from all enabled addons"
  value = {
    monitoring = try(module.addon_monitoring[0].outputs, null)
    alerting   = try(module.addon_alerting[0].outputs, null)
    secrets    = try(module.addon_secrets[0].outputs, null)
    backup     = try(module.addon_backup[0].outputs, null)
  }
}

# -----------------------------------------------------------------------------
# Blueprint Summary
# -----------------------------------------------------------------------------
output "blueprint_summary" {
  description = "Summary of the deployed blueprint configuration"
  value = {
    blueprint    = "three-tier-web"
    size_profile = var.resolved_sizes.profile
    compute_type = var.blueprint_config.compute.type
    db_engine    = var.blueprint_config.database.engine
    cdn_enabled  = var.blueprint_config.cdn.enabled
    environment  = var.context.environment
    addons       = keys(var.enabled_addons)
  }
}
