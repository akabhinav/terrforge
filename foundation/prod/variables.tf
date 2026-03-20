###############################################################################
# TerraForge - Production Foundation Variables
###############################################################################

variable "project" {
  description = "Project name used for resource naming"
  type        = string
  default     = "terraforge"
}

variable "environment" {
  description = "Environment name"
  type        = string
  default     = "prod"
}

variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "us-east-1"
}

# -----------------------------------------------------------------------------
# KMS
# -----------------------------------------------------------------------------

variable "kms_deletion_window_days" {
  description = "Number of days before KMS key deletion"
  type        = number
  default     = 30
}

# -----------------------------------------------------------------------------
# State Management
# -----------------------------------------------------------------------------

variable "state_version_retention_days" {
  description = "Number of days to retain old state file versions"
  type        = number
  default     = 90
}

# -----------------------------------------------------------------------------
# IAM
# -----------------------------------------------------------------------------

variable "trusted_role_arns" {
  description = "ARNs of IAM principals allowed to assume the TerraForge execution role"
  type        = list(string)
}

variable "external_id" {
  description = "External ID for cross-account role assumption"
  type        = string
  sensitive   = true
}

variable "cicd_role_arns" {
  description = "ARNs of IAM principals allowed to assume the CI/CD role"
  type        = list(string)
  default     = []
}

# -----------------------------------------------------------------------------
# Tags
# -----------------------------------------------------------------------------

variable "common_tags" {
  description = "Common tags applied to all resources"
  type        = map(string)
  default     = {}
}
