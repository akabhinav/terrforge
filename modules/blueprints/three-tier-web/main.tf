# =============================================================================
# TerraForge Blueprint: three-tier-web
# Main Module - Wires Together VPC, Compute, Database, and CDN Composites
# =============================================================================
#
# Architecture:
#   ┌─────────────┐     ┌──────────────────┐     ┌─────────────┐
#   │  CloudFront  │────▶│  ECS Fargate/EKS │────▶│  RDS Aurora  │
#   │    (CDN)     │     │   (Compute)       │     │  (Database)  │
#   └─────────────┘     └──────────────────┘     └─────────────┘
#         │                      │                       │
#         └──────────────────────┴───────────────────────┘
#                           │
#                    ┌──────────────┐
#                    │ VPC Standard │
#                    │ (Networking) │
#                    └──────────────┘
#
# Data flow:
#   1. VPC outputs (subnet IDs, security groups) → Compute & Database
#   2. Compute outputs (ALB DNS, target group ARN) → CDN origin
#   3. All outputs aggregated for upstream consumption
# =============================================================================

# -----------------------------------------------------------------------------
# Layer 1: Networking - VPC with public, private, and database subnets
# All other layers depend on VPC outputs for placement and connectivity.
# -----------------------------------------------------------------------------
module "vpc" {
  source = "../../composites/vpc-standard"

  context = var.context

  vpc_config = {
    cidr_block         = local.vpc_cidr
    azs                = local.azs
    enable_nat_gateway = true
    single_nat_gateway = local.single_nat_gateway
    enable_dns_hostnames = true
    enable_dns_support   = true
    enable_flow_logs     = var.blueprint_config.networking.enable_vpc_flow_logs
  }
}

# -----------------------------------------------------------------------------
# Layer 2a: Compute - ECS Fargate
# Deployed when compute.type = "ecs-fargate" (default)
# Receives VPC outputs for task placement in private subnets.
# ALB is placed in public subnets to receive traffic from CloudFront.
# -----------------------------------------------------------------------------
module "ecs" {
  source = "../../composites/ecs-fargate"
  count  = local.use_ecs ? 1 : 0

  context = var.context

  # Wire VPC outputs → ECS placement
  vpc_id             = module.vpc.vpc_id
  private_subnet_ids = module.vpc.private_subnet_ids
  public_subnet_ids  = module.vpc.public_subnet_ids

  ecs_config = {
    container_image   = var.blueprint_config.compute.container_image
    container_port    = var.blueprint_config.compute.container_port
    cpu               = local.compute_cpu
    memory            = local.compute_memory
    desired_count     = local.compute_desired_count
    health_check_path = var.blueprint_config.compute.health_check_path
    enable_execute_command = var.feature_flags.enable_execute_command

    autoscaling = {
      min_capacity = local.compute_min_capacity
      max_capacity = local.compute_max_capacity
    }
  }

  enable_container_insights = var.feature_flags.enable_container_insights
}

# -----------------------------------------------------------------------------
# Layer 2b: Compute - EKS Cluster
# Deployed when compute.type = "eks"
# Receives VPC outputs for node group placement in private subnets.
# -----------------------------------------------------------------------------
module "eks" {
  source = "../../composites/eks-cluster"
  count  = local.use_eks ? 1 : 0

  context = var.context

  # Wire VPC outputs → EKS placement
  vpc_id             = module.vpc.vpc_id
  private_subnet_ids = module.vpc.private_subnet_ids

  eks_config = {
    cluster_version = var.resolved_versions.eks_version
    node_groups = {
      default = {
        desired_size  = local.compute_desired_count
        min_size      = local.compute_min_capacity
        max_size      = local.compute_max_capacity
        instance_types = [] # Determined by size profile in EKS composite
      }
    }
  }

  enable_service_mesh = var.feature_flags.enable_service_mesh
}

# -----------------------------------------------------------------------------
# Layer 3: Database - RDS Aurora (PostgreSQL or MySQL)
# Deployed in database subnets within the VPC.
# Security group allows inbound from compute layer only.
# -----------------------------------------------------------------------------
module "database" {
  source = "../../composites/rds-aurora"

  context = var.context

  # Wire VPC outputs → RDS placement
  vpc_id              = module.vpc.vpc_id
  database_subnet_ids = module.vpc.database_subnet_ids

  # Wire compute security group → RDS ingress
  allowed_security_group_ids = local.use_ecs ? (
    [module.ecs[0].service_security_group_id]
  ) : (
    [module.eks[0].node_security_group_id]
  )

  rds_config = {
    engine                = var.blueprint_config.database.engine
    engine_version        = local.db_engine_version
    instance_class        = local.db_instance_class
    instance_count        = local.db_instance_count
    database_name         = var.blueprint_config.database.database_name
    deletion_protection   = local.deletion_protection
    skip_final_snapshot   = local.skip_final_snapshot
    backup_retention_period = local.db_backup_retention_days
    enable_performance_insights = var.feature_flags.enable_performance_insights
  }
}

# -----------------------------------------------------------------------------
# Layer 4: CDN - CloudFront Distribution
# Fronts the compute layer's ALB for global edge caching.
# Only deployed when CDN is enabled in blueprint config.
# -----------------------------------------------------------------------------
module "cdn" {
  source = "../../composites/cloudfront-distribution"
  count  = var.blueprint_config.cdn.enabled ? 1 : 0

  context = var.context

  # Wire compute ALB → CloudFront origin
  origin_config = {
    domain_name = local.use_ecs ? (
      module.ecs[0].alb_dns_name
    ) : (
      module.eks[0].ingress_dns_name
    )
    origin_protocol_policy = "https-only"
  }

  cloudfront_config = {
    domain_name            = var.blueprint_config.cdn.domain_name
    certificate_arn        = var.blueprint_config.cdn.certificate_arn
    price_class            = local.cdn_price_class
    custom_error_responses = var.blueprint_config.cdn.custom_error_responses
    enable_waf             = var.feature_flags.enable_waf
  }
}
