# TerraForge

**Schema-driven Terraform infrastructure platform with code generation, policy enforcement, and lifecycle management.**

TerraForge transforms declarative YAML/JSON schemas into production-ready Terraform modules, enforces organizational policies via OPA, and provides a complete lifecycle management framework for AWS infrastructure.

## Features

- **Schema-Driven Code Generation** - Define infrastructure in high-level schemas, generate Terraform modules automatically
- **Policy Enforcement** - OPA-based compliance checks integrated into the generation and deployment pipeline
- **Multi-Environment Support** - First-class support for prod, staging, and local (LocalStack) environments
- **Lifecycle Management** - Automated drift detection, cost estimation, and change orchestration
- **GitOps Ready** - Designed for CI/CD pipelines with state locking and remote backends
- **LocalStack Integration** - Full local development and testing without AWS costs

## Quick Start

### Prerequisites

- Python >= 3.11
- Terraform >= 1.5
- Docker and Docker Compose (for LocalStack)
- AWS CLI v2

### Setup

```bash
# Clone the repository
git clone https://github.com/terraforge/terraforge.git
cd terraforge

# Set up the development environment
make setup

# Activate the virtual environment
source .venv/bin/activate

# Validate schemas
make validate-schemas

# Generate Terraform modules from schemas
make generate
```

### Local Development with LocalStack

```bash
# Start LocalStack and bootstrap resources
make localstack-up
make localstack-setup

# Run integration tests
make test-integration

# Stop LocalStack
make localstack-down

# Or run the full cycle
make localstack-test
```

### Running Tests

```bash
# All tests
make test

# Unit tests only
make test-unit

# Integration tests (requires LocalStack)
make test-integration

# Compliance tests
make test-compliance
```

## Architecture

```
terrforge/
  schemas/            # Infrastructure schema definitions (YAML/JSON)
  generator/          # Python code generator (schemas -> Terraform)
  engine/             # Terraform execution engine
  orchestrator/       # Multi-module deployment orchestration
  cli/                # Command-line interface
  lifecycle/          # Drift detection and lifecycle management
  policies/           # OPA policy definitions
  modules/            # Generated Terraform modules (output)
  foundation/         # Bootstrap Terraform (state bucket, locks, IAM)
    prod/             # Production foundation
    staging/          # Staging foundation
  localstack/         # LocalStack configuration and scripts
  tests/
    unit/             # Unit tests
    integration/      # Integration tests (LocalStack)
    compliance/       # Policy compliance tests
  catalog/            # Module catalog and registry
  gitops/             # GitOps pipeline configurations
  docs/               # Documentation source
```

### How It Works

1. **Define** infrastructure in schemas (`schemas/`)
2. **Generate** Terraform modules via the code generator (`generator/`)
3. **Validate** against organizational policies (`policies/`)
4. **Plan/Apply** through the execution engine (`engine/`)
5. **Monitor** with lifecycle management (`lifecycle/`)

## Development Workflow

```bash
# Format code
make fmt

# Run linters
make lint

# Full build pipeline (setup, validate, generate, lint, test)
make all

# Generate documentation
make docs
```

### Terraform Operations

```bash
# Plan against a specific directory
make plan TF_DIR=foundation/prod

# Apply changes
make apply TF_DIR=foundation/prod

# Plan against LocalStack
make plan-local TF_DIR=modules/networking
```

## LocalStack Testing

TerraForge uses LocalStack to emulate AWS services locally. This enables fast iteration on Terraform modules without incurring AWS costs.

See [localstack/README.md](localstack/README.md) for detailed instructions.

### Bootstrapped Resources

| Resource | Name | Purpose |
|----------|------|---------|
| S3 Bucket | `terraforge-state-local` | Terraform state |
| DynamoDB Table | `terraforge-locks` | State locking |
| VPC | `terraforge-local-vpc` | Network testing |

## Foundation Setup

The `foundation/` directory contains Terraform configurations for bootstrapping the state management infrastructure in each environment.

### Production

```bash
cd foundation/prod
terraform init
terraform apply
```

### Staging

```bash
cd foundation/staging
terraform init
terraform apply
```

Each foundation creates:
- S3 bucket with versioning and KMS encryption for state storage
- DynamoDB table for state locking
- KMS key for state encryption
- IAM roles for TerraForge execution and CI/CD

## Configuration

| Environment Variable | Description | Default |
|---------------------|-------------|---------|
| `LOCALSTACK_ENDPOINT` | LocalStack endpoint URL | `http://localhost:4566` |
| `LOCALSTACK_AUTH_TOKEN` | LocalStack Pro license token | (none) |
| `AWS_REGION` | AWS region | `us-east-1` |
| `TF_DIR` | Terraform directory for make targets | (required) |

## License

MIT
