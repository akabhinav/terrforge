# =============================================================================
# TerraForge Composite Module: lambda-api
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
