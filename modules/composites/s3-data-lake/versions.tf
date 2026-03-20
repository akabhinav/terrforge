# =============================================================================
# TerraForge Composite Module: s3-data-lake
# Terraform and Provider Version Constraints
# =============================================================================

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.40.0"
    }
  }
}
