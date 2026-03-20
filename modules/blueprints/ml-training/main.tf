# =============================================================================
# TerraForge Blueprint: ml-training
# Main Module - Wires Together VPC, S3, SageMaker, and EFS
# =============================================================================
#
# Architecture:
#   ┌──────────────────┐     ┌──────────────────┐
#   │ SageMaker         │────▶│   S3 Data Lake   │
#   │  ┌────────────┐  │     │ ┌──────┐┌──────┐ │
#   │  │ Notebook    │  │     │ │ Data ││Model │ │
#   │  └────────────┘  │     │ └──────┘└──────┘ │
#   │  ┌────────────┐  │     └──────────────────┘
#   │  │Training Job│  │            │
#   │  └────────────┘  │     ┌──────────────────┐
#   │  ┌────────────┐  │     │     EFS          │
#   │  │  Endpoint  │  │     │ (Shared Data)    │
#   │  └────────────┘  │     └──────────────────┘
#   └──────────────────┘            │
#            │                      │
#     ┌──────────────────────────────┐
#     │        VPC Standard          │
#     └──────────────────────────────┘
#
# Data flow:
#   1. VPC provides networking for all resources
#   2. S3 stores training data, model artifacts, and outputs
#   3. SageMaker notebook for experimentation and development
#   4. SageMaker training jobs read from S3, write models to S3
#   5. SageMaker endpoint serves trained models (optional)
#   6. EFS provides shared file system for notebooks and training
# =============================================================================

# -----------------------------------------------------------------------------
# Layer 1: Networking - VPC
# SageMaker resources require VPC for network isolation and security.
# Notebook instances and training jobs are placed in private subnets.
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
  }
}

# -----------------------------------------------------------------------------
# Layer 2: S3 Data Lake
# Stores training datasets, model artifacts, and experiment outputs.
# Organized into data/ (input), models/ (output), and experiments/ layers.
# -----------------------------------------------------------------------------
module "data_lake" {
  source = "../../composites/s3-data-lake"

  context = var.context

  s3_config = {
    bucket_name = "${local.name_prefix}-ml-data"
    layers      = ["data", "models", "experiments", "logs"]

    versioning_enabled = true
    encryption_enabled = true

    lifecycle_rules = [
      {
        id      = "experiments-cleanup"
        prefix  = "experiments/"
        enabled = true
        transitions = [
          {
            days          = 90
            storage_class = "STANDARD_IA"
          }
        ]
        expiration_days = 365
      },
      {
        id      = "logs-cleanup"
        prefix  = "logs/"
        enabled = true
        expiration_days = 90
      }
    ]
  }
}

# -----------------------------------------------------------------------------
# Layer 3: SageMaker IAM Role
# Shared execution role for notebook, training jobs, and endpoints.
# Grants access to S3 data lake, EFS, ECR, and CloudWatch.
# -----------------------------------------------------------------------------
resource "aws_iam_role" "sagemaker" {
  name = "${local.name_prefix}-sagemaker-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "sagemaker.amazonaws.com"
        }
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "sagemaker_full" {
  role       = aws_iam_role.sagemaker.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSageMakerFullAccess"
}

resource "aws_iam_role_policy" "sagemaker_s3" {
  name = "${local.name_prefix}-sagemaker-s3"
  role = aws_iam_role.sagemaker.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:ListBucket"
        ]
        Resource = [
          module.data_lake.bucket_arn,
          "${module.data_lake.bucket_arn}/*"
        ]
      }
    ]
  })
}

resource "aws_iam_role_policy" "sagemaker_efs" {
  count = local.deploy_efs ? 1 : 0

  name = "${local.name_prefix}-sagemaker-efs"
  role = aws_iam_role.sagemaker.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "elasticfilesystem:DescribeMountTargets",
          "elasticfilesystem:DescribeFileSystems",
          "elasticfilesystem:CreateMountTarget",
          "elasticfilesystem:ClientMount",
          "elasticfilesystem:ClientWrite",
          "elasticfilesystem:ClientRootAccess"
        ]
        Resource = aws_efs_file_system.this[0].arn
      }
    ]
  })
}

# -----------------------------------------------------------------------------
# Layer 4: SageMaker Security Group
# Controls network access for notebook instances, training, and endpoints.
# -----------------------------------------------------------------------------
resource "aws_security_group" "sagemaker" {
  name_prefix = "${local.name_prefix}-sagemaker-"
  vpc_id      = module.vpc.vpc_id
  description = "Security group for SageMaker resources"

  # Allow all outbound traffic (for pip install, model downloads, etc.)
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound"
  }

  # Allow intra-group traffic (for distributed training)
  ingress {
    from_port = 0
    to_port   = 0
    protocol  = "-1"
    self      = true
    description = "Allow intra-group traffic for distributed training"
  }

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-sagemaker-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# -----------------------------------------------------------------------------
# Layer 5: EFS File System
# Shared file system for notebooks and training jobs.
# Provides persistent storage that survives notebook instance restarts.
# Mount targets are created in each private subnet.
# -----------------------------------------------------------------------------
resource "aws_efs_file_system" "this" {
  count = local.deploy_efs ? 1 : 0

  creation_token   = "${local.name_prefix}-ml-efs"
  encrypted        = true
  performance_mode = try(var.blueprint_config.efs.performance_mode, "generalPurpose")
  throughput_mode  = local.efs_throughput_mode

  # Provisioned throughput (only when throughput_mode = "provisioned")
  provisioned_throughput_in_mibps = local.efs_throughput_mode == "provisioned" ? local.efs_provisioned_throughput : null

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-ml-efs"
  })
}

resource "aws_security_group" "efs" {
  count = local.deploy_efs ? 1 : 0

  name_prefix = "${local.name_prefix}-efs-"
  vpc_id      = module.vpc.vpc_id
  description = "Security group for EFS mount targets"

  ingress {
    from_port       = 2049
    to_port         = 2049
    protocol        = "tcp"
    security_groups = [aws_security_group.sagemaker.id]
    description     = "NFS from SageMaker"
  }

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-efs-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# Mount targets - one per private subnet for high availability
resource "aws_efs_mount_target" "this" {
  for_each = local.deploy_efs ? toset(module.vpc.private_subnet_ids) : toset([])

  file_system_id  = aws_efs_file_system.this[0].id
  subnet_id       = each.value
  security_groups = [aws_security_group.efs[0].id]
}

# -----------------------------------------------------------------------------
# Layer 6: SageMaker Notebook Instance
# Jupyter notebook for interactive ML development and experimentation.
# Connected to VPC, S3 data lake, and EFS for data access.
# -----------------------------------------------------------------------------
resource "aws_sagemaker_notebook_instance" "this" {
  name                    = "${local.name_prefix}-notebook"
  role_arn                = aws_iam_role.sagemaker.arn
  instance_type           = local.notebook_instance_type
  volume_size             = local.notebook_volume_size
  subnet_id               = module.vpc.private_subnet_ids[0]
  security_groups         = [aws_security_group.sagemaker.id]
  direct_internet_access  = try(var.blueprint_config.notebook_config.direct_internet_access, "Enabled")
  root_access             = try(var.blueprint_config.notebook_config.root_access, "Enabled")
  platform_identifier     = try(var.blueprint_config.notebook_config.platform_identifier, "notebook-al2-v2")

  # Lifecycle configuration for auto-setup (if provided)
  lifecycle_config_name = try(var.blueprint_config.notebook_config.lifecycle_config_name, null) != "" ? var.blueprint_config.notebook_config.lifecycle_config_name : null

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-notebook"
  })
}

# -----------------------------------------------------------------------------
# Layer 7: SageMaker Model & Endpoint (Optional)
# For serving trained models. Only deployed when endpoint.enabled = true.
# The model resource references artifacts in the S3 data lake.
# The endpoint serves real-time inference requests.
# -----------------------------------------------------------------------------

# Endpoint configuration - defines the instance type and data capture settings
resource "aws_sagemaker_endpoint_configuration" "this" {
  count = local.deploy_endpoint ? 1 : 0

  name = "${local.name_prefix}-endpoint-config"

  production_variants {
    variant_name           = "primary"
    model_name             = "${local.name_prefix}-model"
    initial_instance_count = try(var.blueprint_config.endpoint.instance_count, 1)
    instance_type          = local.endpoint_instance_type
  }

  # Data capture for model monitoring (optional)
  dynamic "data_capture_config" {
    for_each = try(var.blueprint_config.endpoint.data_capture_pct, 0) > 0 ? [1] : []
    content {
      initial_sampling_percentage = var.blueprint_config.endpoint.data_capture_pct
      destination_s3_uri          = "s3://${module.data_lake.bucket_name}/data-capture"
      enable_capture              = true

      capture_options {
        capture_mode = "Input"
      }
      capture_options {
        capture_mode = "Output"
      }
    }
  }

  tags = local.common_tags
}

# Endpoint - the actual serving endpoint
resource "aws_sagemaker_endpoint" "this" {
  count = local.deploy_endpoint ? 1 : 0

  name                 = "${local.name_prefix}-endpoint"
  endpoint_config_name = aws_sagemaker_endpoint_configuration.this[0].name

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-endpoint"
  })
}

# -----------------------------------------------------------------------------
# CloudWatch Log Group for SageMaker
# Centralized logging for training jobs and endpoint inference.
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "sagemaker" {
  name              = "/aws/sagemaker/${local.name_prefix}"
  retention_in_days = local.is_production ? 90 : 30
  tags              = local.common_tags
}
