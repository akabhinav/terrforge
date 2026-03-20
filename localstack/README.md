# TerraForge - LocalStack Development Environment

## Overview

LocalStack provides a fully functional local AWS cloud stack for development
and testing. This lets you iterate on Terraform modules, test infrastructure
code, and run integration tests without incurring AWS costs or needing live
credentials.

## Prerequisites

- Docker and Docker Compose
- AWS CLI v2
- Terraform >= 1.5
- Python >= 3.11 (for test suite)
- (Optional) `LOCALSTACK_AUTH_TOKEN` for LocalStack Pro features

## Quick Start

```bash
# Start LocalStack
make localstack-up

# Wait for it to become healthy
make localstack-wait

# Bootstrap resources (S3 bucket, DynamoDB table, VPC)
make localstack-setup

# Run integration tests
make test-integration

# Stop LocalStack
make localstack-down
```

Or run the full cycle in one command:

```bash
make localstack-test
```

## Architecture

```
docker-compose.yaml
  └── localstack (container)
        ├── Port 4566  - Gateway (all services)
        └── Ports 4510-4559 - Service-specific ports

localstack/
  ├── setup.sh                   # Bootstrap script (S3, DynamoDB, VPC)
  ├── wait-for-localstack.sh     # Health check poller
  ├── terraform.tfvars.localstack # Terraform variable overrides
  ├── provider_override.tf       # AWS provider -> LocalStack redirect
  └── data/                      # Persisted LocalStack state (git-ignored)
```

## Using with Terraform

To run any Terraform module against LocalStack:

1. Copy the provider override into the module directory:

   ```bash
   cp localstack/provider_override.tf modules/<target>/
   ```

2. Initialize and plan:

   ```bash
   cd modules/<target>
   terraform init
   terraform plan -var-file=../../localstack/terraform.tfvars.localstack
   terraform apply -var-file=../../localstack/terraform.tfvars.localstack -auto-approve
   ```

3. Clean up when done:

   ```bash
   rm modules/<target>/provider_override.tf
   ```

## AWS CLI with LocalStack

Configure the CLI to point to LocalStack:

```bash
export AWS_ENDPOINT_URL=http://localhost:4566
export AWS_ACCESS_KEY_ID=test
export AWS_SECRET_ACCESS_KEY=test
export AWS_DEFAULT_REGION=us-east-1

# Or use --endpoint-url on each command
aws --endpoint-url=http://localhost:4566 s3 ls
aws --endpoint-url=http://localhost:4566 dynamodb list-tables
```

## Bootstrapped Resources

The `setup.sh` script creates:

| Resource | Name / ID | Purpose |
|----------|-----------|---------|
| S3 Bucket | `terraforge-state-local` | Terraform state storage |
| DynamoDB Table | `terraforge-locks` | Terraform state locking |
| VPC | `terraforge-local-vpc` (10.0.0.0/16) | Network testing |
| Public Subnets | 10.0.1.0/24, 10.0.2.0/24 | Public-facing resources |
| Private Subnets | 10.0.10.0/24, 10.0.11.0/24 | Internal resources |

## Persistence

LocalStack state is persisted to `localstack/data/` via volume mount. To reset:

```bash
make localstack-down
rm -rf localstack/data
make localstack-up
```

## Troubleshooting

**LocalStack won't start:**
- Ensure Docker is running: `docker info`
- Check port conflicts: `lsof -i :4566`
- View logs: `docker compose logs localstack`

**Services not available:**
- Check health: `curl http://localhost:4566/_localstack/health | jq .`
- Some services require LocalStack Pro (`LOCALSTACK_AUTH_TOKEN`)

**Terraform errors:**
- Ensure `provider_override.tf` is in the correct directory
- Verify LocalStack is healthy before running Terraform
- Use `-var-file` to pass LocalStack-specific variables
