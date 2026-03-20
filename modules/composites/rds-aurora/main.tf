# =============================================================================
# TerraForge Composite Module: rds-aurora
#
# Creates a production-ready Aurora cluster with encryption, parameter groups,
# security group, and properly configured instances.
#
# LocalStack Compatibility:
#   - RDS Aurora: Supported in LocalStack Pro
#   - KMS: Fully supported
#   - Security Groups: Fully supported
#   - Use provider_override.tf for LocalStack endpoint configuration
# =============================================================================

# -----------------------------------------------------------------------------
# Random password for master user
# -----------------------------------------------------------------------------
resource "random_password" "master" {
  count = var.feature_flags.enabled ? 1 : 0

  length           = 32
  special          = true
  override_special = "!#$%^&*()-_=+[]{}|:,.<>?"
}

# -----------------------------------------------------------------------------
# KMS Key for Encryption at Rest
# -----------------------------------------------------------------------------
resource "aws_kms_key" "this" {
  count = var.feature_flags.enabled && var.rds_config.storage_encrypted ? 1 : 0

  description             = "KMS key for Aurora cluster ${local.name_prefix} encryption"
  deletion_window_in_days = 7
  enable_key_rotation     = true

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-aurora-encryption"
  })
}

resource "aws_kms_alias" "this" {
  count = var.feature_flags.enabled && var.rds_config.storage_encrypted ? 1 : 0

  name          = "alias/${local.name_prefix}-aurora"
  target_key_id = aws_kms_key.this[0].key_id
}

# -----------------------------------------------------------------------------
# DB Subnet Group
# -----------------------------------------------------------------------------
resource "aws_db_subnet_group" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name        = "${local.name_prefix}-aurora"
  description = "Subnet group for Aurora cluster ${local.name_prefix}"
  subnet_ids  = var.subnet_ids

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-aurora-subnet-group"
  })
}

# -----------------------------------------------------------------------------
# Security Group
# -----------------------------------------------------------------------------
resource "aws_security_group" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name_prefix = "${local.name_prefix}-aurora-sg-"
  description = "Security group for Aurora cluster ${local.name_prefix}"
  vpc_id      = var.vpc_id

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-aurora-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group_rule" "ingress_cidr" {
  count = var.feature_flags.enabled && length(var.feature_flags.allowed_cidr_blocks) > 0 ? 1 : 0

  type              = "ingress"
  from_port         = local.port
  to_port           = local.port
  protocol          = "tcp"
  cidr_blocks       = var.feature_flags.allowed_cidr_blocks
  security_group_id = aws_security_group.this[0].id
  description       = "Allow database access from allowed CIDR blocks"
}

resource "aws_security_group_rule" "ingress_sg" {
  for_each = var.feature_flags.enabled ? toset(var.feature_flags.allowed_security_group_ids) : toset([])

  type                     = "ingress"
  from_port                = local.port
  to_port                  = local.port
  protocol                 = "tcp"
  source_security_group_id = each.value
  security_group_id        = aws_security_group.this[0].id
  description              = "Allow database access from security group ${each.value}"
}

resource "aws_security_group_rule" "egress" {
  count = var.feature_flags.enabled ? 1 : 0

  type              = "egress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.this[0].id
  description       = "Allow all outbound traffic"
}

# -----------------------------------------------------------------------------
# Cluster Parameter Group
# -----------------------------------------------------------------------------
resource "aws_rds_cluster_parameter_group" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name_prefix = "${local.name_prefix}-cluster-"
  family      = local.engine_family
  description = "Cluster parameter group for ${local.name_prefix}"

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-cluster-pg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# -----------------------------------------------------------------------------
# Instance Parameter Group
# -----------------------------------------------------------------------------
resource "aws_db_parameter_group" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name_prefix = "${local.name_prefix}-instance-"
  family      = local.engine_family
  description = "Instance parameter group for ${local.name_prefix}"

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-instance-pg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# -----------------------------------------------------------------------------
# Enhanced Monitoring IAM Role
# -----------------------------------------------------------------------------
resource "aws_iam_role" "monitoring" {
  count = var.feature_flags.enabled && var.feature_flags.enable_enhanced_monitoring ? 1 : 0

  name = "${local.name_prefix}-aurora-monitoring"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "monitoring.rds.amazonaws.com"
        }
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  count = var.feature_flags.enabled && var.feature_flags.enable_enhanced_monitoring ? 1 : 0

  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
  role       = aws_iam_role.monitoring[0].name
}

# -----------------------------------------------------------------------------
# Aurora Cluster
# -----------------------------------------------------------------------------
resource "aws_rds_cluster" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  cluster_identifier = "${local.name_prefix}-aurora"
  engine             = var.rds_config.engine
  engine_version     = var.rds_config.engine_version
  database_name      = var.rds_config.database_name
  master_username    = var.rds_config.master_username
  master_password    = random_password.master[0].result
  port               = local.port

  db_subnet_group_name            = aws_db_subnet_group.this[0].name
  vpc_security_group_ids          = [aws_security_group.this[0].id]
  db_cluster_parameter_group_name = aws_rds_cluster_parameter_group.this[0].name

  storage_encrypted = var.rds_config.storage_encrypted
  kms_key_id        = var.rds_config.storage_encrypted ? aws_kms_key.this[0].arn : null

  backup_retention_period  = var.rds_config.backup_retention_period
  preferred_backup_window  = var.rds_config.preferred_backup_window
  deletion_protection      = var.rds_config.deletion_protection
  skip_final_snapshot      = var.rds_config.skip_final_snapshot
  final_snapshot_identifier = var.rds_config.skip_final_snapshot ? null : "${local.name_prefix}-aurora-final-${formatdate("YYYY-MM-DD", timestamp())}"
  copy_tags_to_snapshot    = true

  iam_database_authentication_enabled = var.feature_flags.enable_iam_authentication

  tags = local.common_tags

  lifecycle {
    ignore_changes = [final_snapshot_identifier]
  }
}

# -----------------------------------------------------------------------------
# Aurora Instances
# -----------------------------------------------------------------------------
resource "aws_rds_cluster_instance" "this" {
  count = var.feature_flags.enabled ? var.rds_config.instance_count : 0

  identifier         = "${local.name_prefix}-aurora-${count.index}"
  cluster_identifier = aws_rds_cluster.this[0].id
  engine             = var.rds_config.engine
  engine_version     = var.rds_config.engine_version
  instance_class     = var.rds_config.instance_class

  db_parameter_group_name = aws_db_parameter_group.this[0].name

  performance_insights_enabled = var.feature_flags.enable_performance_insights
  monitoring_interval          = var.feature_flags.enable_enhanced_monitoring ? var.feature_flags.monitoring_interval : 0
  monitoring_role_arn          = var.feature_flags.enable_enhanced_monitoring ? aws_iam_role.monitoring[0].arn : null

  copy_tags_to_snapshot = true
  publicly_accessible   = false

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-aurora-instance-${count.index}"
  })
}

# -----------------------------------------------------------------------------
# Store master password in Secrets Manager
# -----------------------------------------------------------------------------
resource "aws_secretsmanager_secret" "master_password" {
  count = var.feature_flags.enabled ? 1 : 0

  name        = "${local.name_prefix}/aurora/master-password"
  description = "Master password for Aurora cluster ${local.name_prefix}"

  tags = local.common_tags
}

resource "aws_secretsmanager_secret_version" "master_password" {
  count = var.feature_flags.enabled ? 1 : 0

  secret_id = aws_secretsmanager_secret.master_password[0].id
  secret_string = jsonencode({
    username = var.rds_config.master_username
    password = random_password.master[0].result
    host     = aws_rds_cluster.this[0].endpoint
    port     = local.port
    dbname   = var.rds_config.database_name
    engine   = var.rds_config.engine
  })
}
