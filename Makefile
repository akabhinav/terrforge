# =============================================================================
# TerraForge - Build Automation
# =============================================================================

SHELL := /bin/bash
.DEFAULT_GOAL := help

# Configuration
PYTHON ?= python3
VENV_DIR ?= .venv
PIP := $(VENV_DIR)/bin/pip
PYTEST := $(VENV_DIR)/bin/pytest
BLACK := $(VENV_DIR)/bin/black
RUFF := $(VENV_DIR)/bin/ruff
MYPY := $(VENV_DIR)/bin/mypy
TERRAFORGE := $(VENV_DIR)/bin/terraforge-gen

TERRAFORM ?= terraform
DOCKER_COMPOSE ?= docker compose

LOCALSTACK_ENDPOINT ?= http://localhost:4566

# Source directories
SRC_DIRS := generator engine orchestrator cli lifecycle
TEST_DIR := tests
SCHEMA_DIR := schemas

# =============================================================================
# Help
# =============================================================================

.PHONY: help
help: ## Show this help message
	@echo "TerraForge - Build Automation"
	@echo ""
	@echo "Usage: make [target]"
	@echo ""
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2}'

# =============================================================================
# Setup & Dependencies
# =============================================================================

.PHONY: setup
setup: venv install ## Full development environment setup
	@echo "Development environment ready."
	@echo "Activate with: source $(VENV_DIR)/bin/activate"

.PHONY: venv
venv: ## Create Python virtual environment
	$(PYTHON) -m venv $(VENV_DIR)
	$(PIP) install --upgrade pip setuptools wheel

.PHONY: install
install: ## Install project dependencies (dev + docs)
	$(PIP) install -e ".[dev,docs]"

# =============================================================================
# Code Generation
# =============================================================================

.PHONY: generate
generate: ## Run code generator for all schemas
	@echo "Running TerraForge code generator..."
	$(TERRAFORGE) generate --schema-dir $(SCHEMA_DIR) --output-dir modules/

.PHONY: validate-schemas
validate-schemas: ## Validate all schemas against meta-schema
	@echo "Validating schemas..."
	$(TERRAFORGE) validate --schema-dir $(SCHEMA_DIR)

# =============================================================================
# Testing
# =============================================================================

.PHONY: test
test: ## Run all Python tests
	$(PYTEST) $(TEST_DIR) \
		--cov=$(firstword $(SRC_DIRS)) \
		--cov-report=term-missing \
		--cov-report=html:reports/coverage

.PHONY: test-unit
test-unit: ## Run unit tests only
	$(PYTEST) $(TEST_DIR)/unit -m unit \
		--cov=$(firstword $(SRC_DIRS)) \
		--cov-report=term-missing

.PHONY: test-integration
test-integration: ## Run integration tests (requires LocalStack)
	LOCALSTACK_ENDPOINT=$(LOCALSTACK_ENDPOINT) \
	$(PYTEST) $(TEST_DIR)/integration -m integration -v

.PHONY: test-compliance
test-compliance: ## Run compliance/policy tests
	$(PYTEST) $(TEST_DIR)/compliance -m compliance -v

# =============================================================================
# LocalStack
# =============================================================================

.PHONY: localstack-up
localstack-up: ## Start LocalStack containers
	$(DOCKER_COMPOSE) up -d
	@echo "LocalStack starting... run 'make localstack-wait' to wait for readiness"

.PHONY: localstack-down
localstack-down: ## Stop LocalStack containers
	$(DOCKER_COMPOSE) down

.PHONY: localstack-wait
localstack-wait: ## Wait for LocalStack to become healthy
	@bash localstack/wait-for-localstack.sh

.PHONY: localstack-setup
localstack-setup: localstack-wait ## Bootstrap LocalStack resources (S3, DynamoDB, VPC)
	@bash localstack/setup.sh

.PHONY: localstack-logs
localstack-logs: ## Tail LocalStack container logs
	$(DOCKER_COMPOSE) logs -f localstack

.PHONY: localstack-test
localstack-test: localstack-up localstack-setup test-integration localstack-down ## Full LocalStack test cycle (up, setup, test, down)

.PHONY: localstack-reset
localstack-reset: localstack-down ## Reset LocalStack (remove persisted data)
	rm -rf localstack/data
	$(MAKE) localstack-up

# =============================================================================
# Terraform
# =============================================================================

.PHONY: plan
plan: ## Run terraform plan (set TF_DIR to target directory)
	@if [ -z "$(TF_DIR)" ]; then \
		echo "Usage: make plan TF_DIR=foundation/prod"; \
		exit 1; \
	fi
	cd $(TF_DIR) && $(TERRAFORM) init && $(TERRAFORM) plan

.PHONY: apply
apply: ## Run terraform apply (set TF_DIR to target directory)
	@if [ -z "$(TF_DIR)" ]; then \
		echo "Usage: make apply TF_DIR=foundation/prod"; \
		exit 1; \
	fi
	cd $(TF_DIR) && $(TERRAFORM) init && $(TERRAFORM) apply

.PHONY: plan-local
plan-local: ## Run terraform plan against LocalStack (set TF_DIR)
	@if [ -z "$(TF_DIR)" ]; then \
		echo "Usage: make plan-local TF_DIR=modules/networking"; \
		exit 1; \
	fi
	cp localstack/provider_override.tf $(TF_DIR)/provider_override.tf
	cd $(TF_DIR) && $(TERRAFORM) init && \
		$(TERRAFORM) plan -var-file=../../localstack/terraform.tfvars.localstack
	rm -f $(TF_DIR)/provider_override.tf

# =============================================================================
# Linting & Formatting
# =============================================================================

.PHONY: lint
lint: ## Run all linters
	$(RUFF) check $(SRC_DIRS) $(TEST_DIR)
	$(MYPY) $(SRC_DIRS)
	$(TERRAFORM) fmt -check -recursive modules/ foundation/

.PHONY: fmt
fmt: ## Format all code
	$(BLACK) $(SRC_DIRS) $(TEST_DIR)
	$(RUFF) check --fix $(SRC_DIRS) $(TEST_DIR)
	$(TERRAFORM) fmt -recursive modules/ foundation/

# =============================================================================
# Documentation
# =============================================================================

.PHONY: docs
docs: ## Generate documentation
	$(VENV_DIR)/bin/mkdocs build -d reports/docs

.PHONY: docs-serve
docs-serve: ## Serve documentation locally
	$(VENV_DIR)/bin/mkdocs serve

# =============================================================================
# Cleanup
# =============================================================================

.PHONY: clean
clean: ## Clean generated files and caches
	rm -rf reports/
	rm -rf .pytest_cache/
	rm -rf .mypy_cache/
	rm -rf .ruff_cache/
	rm -rf dist/ build/ *.egg-info
	find . -type d -name __pycache__ -exec rm -rf {} + 2>/dev/null || true
	find . -type f -name '*.pyc' -delete 2>/dev/null || true
	find . -type f -name 'provider_override.tf' -not -path './localstack/*' -delete 2>/dev/null || true

.PHONY: clean-all
clean-all: clean ## Clean everything including venv and LocalStack data
	rm -rf $(VENV_DIR)
	rm -rf localstack/data

# =============================================================================
# Full Pipeline
# =============================================================================

.PHONY: all
all: setup validate-schemas generate lint test ## Full build pipeline
	@echo ""
	@echo "================================================"
	@echo "  TerraForge full build pipeline complete."
	@echo "================================================"
