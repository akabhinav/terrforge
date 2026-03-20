# =============================================================================
# TerraForge Composite Module: s3-data-lake
#
# Creates an S3 bucket configured for data lake usage with lifecycle rules,
# encryption, versioning, optional replication, and inventory.
#
# LocalStack Compatibility:
#   - S3: Fully supported
#   - KMS: Fully supported
#   - S3 Lifecycle: Fully supported
#   - S3 Replication: Supported in LocalStack Pro
#   - S3 Inventory: Supported in LocalStack Pro
#   - Use provider_override.tf for LocalStack endpoint configuration
# =============================================================================

# -----------------------------------------------------------------------------
# Data Sources
# -----------------------------------------------------------------------------
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# -----------------------------------------------------------------------------
# KMS Key for SSE-KMS Encryption
# -----------------------------------------------------------------------------
resource "aws_kms_key" "this" {
  count = var.feature_flags.enabled && var.datalake_config.encryption_type == "aws:kms" ? 1 : 0

  description             = "KMS key for S3 data lake bucket ${local.bucket_name}"
  deletion_window_in_days = 7
  enable_key_rotation     = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowRootAccount"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      },
      {
        Sid    = "AllowS3Service"
        Effect = "Allow"
        Principal = {
          Service = "s3.amazonaws.com"
        }
        Action = [
          "kms:Decrypt",
          "kms:GenerateDataKey"
        ]
        Resource = "*"
      }
    ]
  })

  tags = merge(local.common_tags, {
    Name = "${local.bucket_name}-s3-encryption"
  })
}

resource "aws_kms_alias" "this" {
  count = var.feature_flags.enabled && var.datalake_config.encryption_type == "aws:kms" ? 1 : 0

  name          = "alias/${local.bucket_name}-s3"
  target_key_id = aws_kms_key.this[0].key_id
}

# -----------------------------------------------------------------------------
# S3 Bucket
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket        = local.bucket_name
  force_destroy = var.feature_flags.force_destroy

  tags = merge(local.common_tags, {
    Name = local.bucket_name
  })
}

# -----------------------------------------------------------------------------
# Bucket Versioning
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_versioning" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  versioning_configuration {
    status = var.datalake_config.enable_versioning ? "Enabled" : "Suspended"
  }
}

# -----------------------------------------------------------------------------
# Server-Side Encryption
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.datalake_config.encryption_type
      kms_master_key_id = var.datalake_config.encryption_type == "aws:kms" ? aws_kms_key.this[0].arn : null
    }
    bucket_key_enabled = var.datalake_config.encryption_type == "aws:kms" ? true : false
  }
}

# -----------------------------------------------------------------------------
# Public Access Block
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_public_access_block" "this" {
  count = var.feature_flags.enabled && var.feature_flags.block_public_access ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# -----------------------------------------------------------------------------
# Lifecycle Rules
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_lifecycle_configuration" "this" {
  count = var.feature_flags.enabled && length(var.datalake_config.lifecycle_rules) > 0 ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  dynamic "rule" {
    for_each = local.lifecycle_rules_map
    content {
      id     = rule.value.id
      status = rule.value.enabled ? "Enabled" : "Disabled"

      filter {
        prefix = rule.value.prefix
      }

      # Transition to Standard-IA
      dynamic "transition" {
        for_each = rule.value.transition_ia_days > 0 ? [1] : []
        content {
          days          = rule.value.transition_ia_days
          storage_class = "STANDARD_IA"
        }
      }

      # Transition to Glacier
      dynamic "transition" {
        for_each = rule.value.transition_glacier_days > 0 ? [1] : []
        content {
          days          = rule.value.transition_glacier_days
          storage_class = "GLACIER"
        }
      }

      # Transition to Glacier Deep Archive
      dynamic "transition" {
        for_each = rule.value.transition_deep_archive_days > 0 ? [1] : []
        content {
          days          = rule.value.transition_deep_archive_days
          storage_class = "DEEP_ARCHIVE"
        }
      }

      # Expiration
      dynamic "expiration" {
        for_each = rule.value.expiration_days > 0 ? [1] : []
        content {
          days = rule.value.expiration_days
        }
      }

      # Noncurrent version expiration
      dynamic "noncurrent_version_expiration" {
        for_each = rule.value.noncurrent_expiration_days > 0 ? [1] : []
        content {
          noncurrent_days = rule.value.noncurrent_expiration_days
        }
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

# -----------------------------------------------------------------------------
# Bucket Policy - Enforce encryption and deny insecure transport
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_policy" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.this[0].arn,
          "${aws_s3_bucket.this[0].arn}/*"
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      },
      {
        Sid       = "DenyUnencryptedUploads"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.this[0].arn}/*"
        Condition = {
          StringNotEquals = {
            "s3:x-amz-server-side-encryption" = var.datalake_config.encryption_type
          }
        }
      }
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.this]
}

# -----------------------------------------------------------------------------
# S3 Logging Bucket (optional)
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "logging" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket        = "${local.bucket_name}-access-logs"
  force_destroy = var.feature_flags.force_destroy

  tags = merge(local.common_tags, {
    Name = "${local.bucket_name}-access-logs"
  })
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logging" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket = aws_s3_bucket.logging[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "logging" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket = aws_s3_bucket.logging[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_logging" "this" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  target_bucket = aws_s3_bucket.logging[0].id
  target_prefix = "access-logs/"
}

# -----------------------------------------------------------------------------
# S3 Inventory (optional)
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_inventory" "this" {
  count = var.feature_flags.enabled && var.datalake_config.enable_inventory ? 1 : 0

  bucket = aws_s3_bucket.this[0].id
  name   = "${local.bucket_name}-inventory"

  included_object_versions = "All"

  schedule {
    frequency = "Weekly"
  }

  destination {
    bucket {
      format     = "CSV"
      bucket_arn = aws_s3_bucket.this[0].arn
      prefix     = "_inventory/"
    }
  }

  optional_fields = [
    "Size",
    "LastModifiedDate",
    "StorageClass",
    "ETag",
    "IsMultipartUploaded",
    "EncryptionStatus",
    "IntelligentTieringAccessTier",
  ]
}

# -----------------------------------------------------------------------------
# Replication Configuration (optional)
# NOTE: Requires a separate AWS provider for the destination region
# and a destination bucket. This creates the IAM role and policy for
# replication. The actual replication bucket must be provided separately.
# -----------------------------------------------------------------------------
resource "aws_iam_role" "replication" {
  count = var.feature_flags.enabled && var.datalake_config.enable_replication ? 1 : 0

  name = "${local.bucket_name}-replication-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "s3.amazonaws.com"
        }
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy" "replication" {
  count = var.feature_flags.enabled && var.datalake_config.enable_replication ? 1 : 0

  name = "${local.bucket_name}-replication-policy"
  role = aws_iam_role.replication[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = [
          "s3:GetReplicationConfiguration",
          "s3:ListBucket"
        ]
        Effect   = "Allow"
        Resource = aws_s3_bucket.this[0].arn
      },
      {
        Action = [
          "s3:GetObjectVersionForReplication",
          "s3:GetObjectVersionAcl",
          "s3:GetObjectVersionTagging"
        ]
        Effect   = "Allow"
        Resource = "${aws_s3_bucket.this[0].arn}/*"
      }
    ]
  })
}
