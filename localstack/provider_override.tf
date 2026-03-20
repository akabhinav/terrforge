# =============================================================================
# TerraForge - LocalStack Provider Override
#
# Copy or symlink this file into any Terraform root module directory to
# redirect all AWS API calls to LocalStack.
#
# Usage:
#   cp localstack/provider_override.tf modules/<target>/provider_override.tf
#   terraform init
#   terraform plan -var-file=../../localstack/terraform.tfvars.localstack
# =============================================================================

provider "aws" {
  access_key = "test"
  secret_key = "test"
  region     = "us-east-1"

  # LocalStack endpoint
  endpoints {
    acm            = "http://localhost:4566"
    apigateway     = "http://localhost:4566"
    cloudformation = "http://localhost:4566"
    cloudfront     = "http://localhost:4566"
    cloudwatch     = "http://localhost:4566"
    dynamodb       = "http://localhost:4566"
    ec2            = "http://localhost:4566"
    ecs            = "http://localhost:4566"
    efs            = "http://localhost:4566"
    eks            = "http://localhost:4566"
    elasticache    = "http://localhost:4566"
    events         = "http://localhost:4566"
    iam            = "http://localhost:4566"
    kms            = "http://localhost:4566"
    lambda         = "http://localhost:4566"
    rds            = "http://localhost:4566"
    route53        = "http://localhost:4566"
    s3             = "http://localhost:4566"
    sns            = "http://localhost:4566"
    sqs            = "http://localhost:4566"
    sts            = "http://localhost:4566"
  }

  # Skip AWS-specific validation that doesn't apply to LocalStack
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true

  # S3 force path style is required for LocalStack
  s3_use_path_style = true
}

# Override the Terraform backend to use local state when testing with LocalStack.
# Uncomment the block below if you want to avoid configuring an S3 backend
# against LocalStack and instead keep state purely local.
#
# terraform {
#   backend "local" {
#     path = "terraform.tfstate"
#   }
# }
