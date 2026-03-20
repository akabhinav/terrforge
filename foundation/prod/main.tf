###############################################################################
# TerraForge - Production Foundation
#
# Provisions the foundational resources required for TerraForge in production:
#   - S3 bucket for Terraform state (versioned, encrypted)
#   - DynamoDB table for state locking
#   - KMS key for state encryption
#   - IAM roles for TerraForge execution
###############################################################################

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # After initial bootstrap, migrate state into this backend.
  # Comment out for first-time apply, then uncomment and run `terraform init -migrate-state`.
  backend "s3" {
    bucket         = "terraforge-state-prod"
    key            = "foundation/prod/terraform.tfstate"
    region         = "us-east-1"
    dynamodb_table = "terraforge-locks-prod"
    encrypt        = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
      Component   = "foundation"
    }
  }
}

# -----------------------------------------------------------------------------
# Data Sources
# -----------------------------------------------------------------------------

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# -----------------------------------------------------------------------------
# KMS Key for State Encryption
# -----------------------------------------------------------------------------

resource "aws_kms_key" "state_encryption" {
  description             = "TerraForge state encryption key - ${var.environment}"
  deletion_window_in_days = var.kms_deletion_window_days
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.kms_policy.json

  tags = {
    Name = "${var.project}-state-key-${var.environment}"
  }
}

resource "aws_kms_alias" "state_encryption" {
  name          = "alias/${var.project}-state-${var.environment}"
  target_key_id = aws_kms_key.state_encryption.key_id
}

data "aws_iam_policy_document" "kms_policy" {
  # Allow root account full access
  statement {
    sid    = "RootAccess"
    effect = "Allow"
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
    actions   = ["kms:*"]
    resources = ["*"]
  }

  # Allow TerraForge execution role to use the key
  statement {
    sid    = "TerraForgeAccess"
    effect = "Allow"
    principals {
      type        = "AWS"
      identifiers = [aws_iam_role.terraforge_execution.arn]
    }
    actions = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
    ]
    resources = ["*"]
  }
}

# -----------------------------------------------------------------------------
# S3 Bucket for Terraform State
# -----------------------------------------------------------------------------

resource "aws_s3_bucket" "state" {
  bucket = "${var.project}-state-${var.environment}"

  # Prevent accidental deletion
  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name = "${var.project}-state-${var.environment}"
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.state_encryption.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-old-versions"
    status = "Enabled"

    noncurrent_version_expiration {
      noncurrent_days = var.state_version_retention_days
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_bucket_policy.json
}

data "aws_iam_policy_document" "state_bucket_policy" {
  # Enforce TLS
  statement {
    sid    = "EnforceTLS"
    effect = "Deny"
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    actions   = ["s3:*"]
    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

# -----------------------------------------------------------------------------
# DynamoDB Table for State Locking
# -----------------------------------------------------------------------------

resource "aws_dynamodb_table" "locks" {
  name         = "${var.project}-locks-${var.environment}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.state_encryption.arn
  }

  tags = {
    Name = "${var.project}-locks-${var.environment}"
  }

  lifecycle {
    prevent_destroy = true
  }
}

# -----------------------------------------------------------------------------
# IAM Role - TerraForge Execution
# -----------------------------------------------------------------------------

resource "aws_iam_role" "terraforge_execution" {
  name               = "${var.project}-execution-${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.execution_assume.json
  max_session_duration = 3600

  tags = {
    Name = "${var.project}-execution-${var.environment}"
  }
}

data "aws_iam_policy_document" "execution_assume" {
  statement {
    effect = "Allow"
    principals {
      type = "AWS"
      identifiers = var.trusted_role_arns
    }
    actions = ["sts:AssumeRole"]
    condition {
      test     = "StringEquals"
      variable = "sts:ExternalId"
      values   = [var.external_id]
    }
  }
}

resource "aws_iam_role_policy" "execution_state_access" {
  name   = "state-access"
  role   = aws_iam_role.terraforge_execution.id
  policy = data.aws_iam_policy_document.execution_state_access.json
}

data "aws_iam_policy_document" "execution_state_access" {
  # S3 state bucket access
  statement {
    sid    = "StateBucketAccess"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:ListBucket",
    ]
    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]
  }

  # DynamoDB lock table access
  statement {
    sid    = "LockTableAccess"
    effect = "Allow"
    actions = [
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:DeleteItem",
    ]
    resources = [aws_dynamodb_table.locks.arn]
  }

  # KMS access for state encryption
  statement {
    sid    = "KMSAccess"
    effect = "Allow"
    actions = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "kms:DescribeKey",
    ]
    resources = [aws_kms_key.state_encryption.arn]
  }
}

# IAM Role for TerraForge CI/CD pipeline
resource "aws_iam_role" "terraforge_cicd" {
  name               = "${var.project}-cicd-${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.cicd_assume.json

  tags = {
    Name = "${var.project}-cicd-${var.environment}"
  }
}

data "aws_iam_policy_document" "cicd_assume" {
  statement {
    effect = "Allow"
    principals {
      type        = "AWS"
      identifiers = var.cicd_role_arns
    }
    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role_policy_attachment" "cicd_execution" {
  role       = aws_iam_role.terraforge_cicd.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# -----------------------------------------------------------------------------
# Outputs
# -----------------------------------------------------------------------------

output "state_bucket_name" {
  description = "Name of the S3 bucket for Terraform state"
  value       = aws_s3_bucket.state.id
}

output "state_bucket_arn" {
  description = "ARN of the S3 bucket for Terraform state"
  value       = aws_s3_bucket.state.arn
}

output "lock_table_name" {
  description = "Name of the DynamoDB table for state locking"
  value       = aws_dynamodb_table.locks.name
}

output "lock_table_arn" {
  description = "ARN of the DynamoDB table for state locking"
  value       = aws_dynamodb_table.locks.arn
}

output "kms_key_arn" {
  description = "ARN of the KMS key for state encryption"
  value       = aws_kms_key.state_encryption.arn
}

output "kms_key_alias" {
  description = "Alias of the KMS key"
  value       = aws_kms_alias.state_encryption.name
}

output "execution_role_arn" {
  description = "ARN of the TerraForge execution IAM role"
  value       = aws_iam_role.terraforge_execution.arn
}

output "cicd_role_arn" {
  description = "ARN of the TerraForge CI/CD IAM role"
  value       = aws_iam_role.terraforge_cicd.arn
}
