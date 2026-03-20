"""
TerraForge - Pytest Configuration and Shared Fixtures

Provides fixtures for unit, integration, and compliance testing.
Integration tests require a running LocalStack instance.
"""

from __future__ import annotations

import json
import os
import subprocess
import time
from typing import Any, Generator

import boto3
import pytest
from botocore.config import Config as BotoConfig


# =============================================================================
# Markers
# =============================================================================


def pytest_configure(config: pytest.Config) -> None:
    """Register custom markers."""
    config.addinivalue_line("markers", "unit: Unit tests (no external dependencies)")
    config.addinivalue_line("markers", "integration: Integration tests (requires LocalStack)")
    config.addinivalue_line("markers", "compliance: Policy compliance tests")
    config.addinivalue_line("markers", "slow: Tests that take a long time to run")


# =============================================================================
# LocalStack Fixtures
# =============================================================================


@pytest.fixture(scope="session")
def localstack_endpoint() -> str:
    """Return the LocalStack endpoint URL from environment or default."""
    return os.environ.get("LOCALSTACK_ENDPOINT", "http://localhost:4566")


@pytest.fixture(scope="session")
def aws_credentials() -> dict[str, str]:
    """Return dummy AWS credentials for LocalStack.

    These are the default test credentials that LocalStack accepts.
    """
    return {
        "aws_access_key_id": "test",
        "aws_secret_access_key": "test",
        "region_name": "us-east-1",
    }


@pytest.fixture(scope="session")
def aws_session(aws_credentials: dict[str, str]) -> boto3.Session:
    """Create a boto3 session configured for LocalStack."""
    return boto3.Session(
        aws_access_key_id=aws_credentials["aws_access_key_id"],
        aws_secret_access_key=aws_credentials["aws_secret_access_key"],
        region_name=aws_credentials["region_name"],
    )


@pytest.fixture(scope="session")
def boto_config() -> BotoConfig:
    """Return a boto3 config suitable for LocalStack."""
    return BotoConfig(
        retries={"max_attempts": 3, "mode": "standard"},
        connect_timeout=5,
        read_timeout=10,
    )


@pytest.fixture(scope="session")
def s3_client(
    aws_session: boto3.Session,
    localstack_endpoint: str,
    boto_config: BotoConfig,
) -> Any:
    """Create an S3 client pointing to LocalStack."""
    return aws_session.client(
        "s3",
        endpoint_url=localstack_endpoint,
        config=boto_config,
    )


@pytest.fixture(scope="session")
def dynamodb_client(
    aws_session: boto3.Session,
    localstack_endpoint: str,
    boto_config: BotoConfig,
) -> Any:
    """Create a DynamoDB client pointing to LocalStack."""
    return aws_session.client(
        "dynamodb",
        endpoint_url=localstack_endpoint,
        config=boto_config,
    )


@pytest.fixture(scope="session")
def iam_client(
    aws_session: boto3.Session,
    localstack_endpoint: str,
    boto_config: BotoConfig,
) -> Any:
    """Create an IAM client pointing to LocalStack."""
    return aws_session.client(
        "iam",
        endpoint_url=localstack_endpoint,
        config=boto_config,
    )


@pytest.fixture(scope="session")
def ec2_client(
    aws_session: boto3.Session,
    localstack_endpoint: str,
    boto_config: BotoConfig,
) -> Any:
    """Create an EC2 client pointing to LocalStack."""
    return aws_session.client(
        "ec2",
        endpoint_url=localstack_endpoint,
        config=boto_config,
    )


@pytest.fixture(scope="session")
def sqs_client(
    aws_session: boto3.Session,
    localstack_endpoint: str,
    boto_config: BotoConfig,
) -> Any:
    """Create an SQS client pointing to LocalStack."""
    return aws_session.client(
        "sqs",
        endpoint_url=localstack_endpoint,
        config=boto_config,
    )


@pytest.fixture(scope="session")
def sns_client(
    aws_session: boto3.Session,
    localstack_endpoint: str,
    boto_config: BotoConfig,
) -> Any:
    """Create an SNS client pointing to LocalStack."""
    return aws_session.client(
        "sns",
        endpoint_url=localstack_endpoint,
        config=boto_config,
    )


# =============================================================================
# Terraform Runner Fixture
# =============================================================================


class TerraformRunner:
    """Helper class for running Terraform commands in tests."""

    def __init__(self, working_dir: str, localstack_endpoint: str) -> None:
        self.working_dir = working_dir
        self.localstack_endpoint = localstack_endpoint
        self.env = {
            **os.environ,
            "AWS_ACCESS_KEY_ID": "test",
            "AWS_SECRET_ACCESS_KEY": "test",
            "AWS_DEFAULT_REGION": "us-east-1",
        }

    def init(self, **kwargs: Any) -> subprocess.CompletedProcess[str]:
        """Run terraform init."""
        return self._run(["terraform", "init", "-no-color"], **kwargs)

    def plan(
        self, var_file: str | None = None, **kwargs: Any
    ) -> subprocess.CompletedProcess[str]:
        """Run terraform plan."""
        cmd = ["terraform", "plan", "-no-color"]
        if var_file:
            cmd.extend(["-var-file", var_file])
        return self._run(cmd, **kwargs)

    def apply(
        self, var_file: str | None = None, **kwargs: Any
    ) -> subprocess.CompletedProcess[str]:
        """Run terraform apply with auto-approve."""
        cmd = ["terraform", "apply", "-auto-approve", "-no-color"]
        if var_file:
            cmd.extend(["-var-file", var_file])
        return self._run(cmd, **kwargs)

    def destroy(self, **kwargs: Any) -> subprocess.CompletedProcess[str]:
        """Run terraform destroy with auto-approve."""
        return self._run(
            ["terraform", "destroy", "-auto-approve", "-no-color"], **kwargs
        )

    def output(self, name: str | None = None) -> Any:
        """Get terraform output as JSON."""
        cmd = ["terraform", "output", "-json", "-no-color"]
        if name:
            cmd.append(name)
        result = self._run(cmd)
        return json.loads(result.stdout)

    def _run(
        self, cmd: list[str], **kwargs: Any
    ) -> subprocess.CompletedProcess[str]:
        """Execute a terraform command."""
        return subprocess.run(
            cmd,
            cwd=self.working_dir,
            env=self.env,
            capture_output=True,
            text=True,
            timeout=kwargs.get("timeout", 300),
            check=kwargs.get("check", True),
        )


@pytest.fixture
def terraform_runner(
    tmp_path: Any,
    localstack_endpoint: str,
) -> Generator[TerraformRunner, None, None]:
    """Provide a TerraformRunner configured for LocalStack.

    Creates a temporary working directory and cleans up after the test.
    """
    runner = TerraformRunner(
        working_dir=str(tmp_path),
        localstack_endpoint=localstack_endpoint,
    )
    yield runner
    # Cleanup: attempt destroy, but don't fail if it errors
    try:
        runner.destroy(check=False)
    except Exception:
        pass


# =============================================================================
# Utility Fixtures
# =============================================================================


@pytest.fixture
def project_root() -> str:
    """Return the absolute path to the project root."""
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


@pytest.fixture
def schema_dir(project_root: str) -> str:
    """Return the absolute path to the schemas directory."""
    return os.path.join(project_root, "schemas")


@pytest.fixture
def localstack_provider_override(project_root: str) -> str:
    """Return the path to the LocalStack provider override file."""
    return os.path.join(project_root, "localstack", "provider_override.tf")
