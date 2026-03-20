"""
State Manager for TerraForge multi-stack deployments.

Configures per-stack S3 backend paths, DynamoDB locking, state file isolation,
and supports LocalStack S3/DynamoDB endpoints for local development.
"""

from __future__ import annotations

import json
import os
import subprocess
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any


@dataclass
class BackendConfig:
    """Configuration for a single stack's Terraform S3 backend."""

    bucket: str
    key: str
    region: str
    dynamodb_table: str
    encrypt: bool = True
    s3_endpoint: str | None = None
    dynamodb_endpoint: str | None = None


@dataclass
class StateManagerConfig:
    """Global state management configuration."""

    bucket: str
    region: str
    dynamodb_table: str
    key_prefix: str = "terrforge"
    encrypt: bool = True
    s3_endpoint: str | None = None
    dynamodb_endpoint: str | None = None


class StateError(Exception):
    """Raised when a state management operation fails."""


class StateManager:
    """
    Manages Terraform state files across multiple stacks.

    Each stack gets an isolated state file in S3 with a DynamoDB lock entry
    to prevent concurrent modifications. Supports LocalStack endpoints for
    local development and testing.
    """

    def __init__(self, config: StateManagerConfig) -> None:
        self._config = config
        self._stack_backends: dict[str, BackendConfig] = {}

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> StateManager:
        """Create a StateManager from a configuration dictionary."""
        config = StateManagerConfig(
            bucket=data["bucket"],
            region=data.get("region", "us-east-1"),
            dynamodb_table=data.get("dynamodb_table", "terrforge-locks"),
            key_prefix=data.get("key_prefix", "terrforge"),
            encrypt=data.get("encrypt", True),
            s3_endpoint=data.get("s3_endpoint"),
            dynamodb_endpoint=data.get("dynamodb_endpoint"),
        )
        return cls(config)

    @classmethod
    def for_localstack(
        cls,
        bucket: str = "terrforge-state",
        region: str = "us-east-1",
        localstack_url: str = "http://localhost:4566",
    ) -> StateManager:
        """
        Create a StateManager configured for LocalStack.

        Useful for local development and integration testing without
        requiring real AWS credentials.
        """
        config = StateManagerConfig(
            bucket=bucket,
            region=region,
            dynamodb_table="terrforge-locks",
            key_prefix="terrforge",
            encrypt=False,
            s3_endpoint=localstack_url,
            dynamodb_endpoint=localstack_url,
        )
        return cls(config)

    def get_backend_config(self, stack_name: str, environment: str = "default") -> BackendConfig:
        """
        Get or create the backend configuration for a stack.

        The state key is structured as:
            {key_prefix}/{environment}/{stack_name}/terraform.tfstate
        """
        cache_key = f"{environment}/{stack_name}"
        if cache_key in self._stack_backends:
            return self._stack_backends[cache_key]

        backend = BackendConfig(
            bucket=self._config.bucket,
            key=f"{self._config.key_prefix}/{environment}/{stack_name}/terraform.tfstate",
            region=self._config.region,
            dynamodb_table=self._config.dynamodb_table,
            encrypt=self._config.encrypt,
            s3_endpoint=self._config.s3_endpoint,
            dynamodb_endpoint=self._config.dynamodb_endpoint,
        )
        self._stack_backends[cache_key] = backend
        return backend

    def generate_backend_tf(self, stack_name: str, environment: str = "default") -> str:
        """
        Generate the Terraform backend configuration block as HCL.

        Returns the HCL string to be written to a backend.tf file.
        """
        backend = self.get_backend_config(stack_name, environment)

        lines = [
            'terraform {',
            '  backend "s3" {',
            f'    bucket         = "{backend.bucket}"',
            f'    key            = "{backend.key}"',
            f'    region         = "{backend.region}"',
            f'    dynamodb_table = "{backend.dynamodb_table}"',
            f'    encrypt        = {str(backend.encrypt).lower()}',
        ]

        if backend.s3_endpoint:
            lines.extend([
                '',
                '    # LocalStack / custom endpoint configuration',
                f'    endpoints = {{',
                f'      s3       = "{backend.s3_endpoint}"',
                f'      dynamodb = "{backend.dynamodb_endpoint or backend.s3_endpoint}"',
                f'    }}',
                '',
                '    skip_credentials_validation = true',
                '    skip_metadata_api_check     = true',
                '    skip_requesting_account_id  = true',
                '    skip_s3_checksum            = true',
                '    use_path_style              = true',
            ])

        lines.extend([
            '  }',
            '}',
            '',
        ])

        return '\n'.join(lines)

    def write_backend_tf(
        self, stack_name: str, stack_dir: str | Path, environment: str = "default"
    ) -> Path:
        """
        Write the backend.tf file into the stack's working directory.

        Returns the path to the written file.
        """
        stack_dir = Path(stack_dir)
        stack_dir.mkdir(parents=True, exist_ok=True)

        backend_path = stack_dir / "backend.tf"
        backend_content = self.generate_backend_tf(stack_name, environment)
        backend_path.write_text(backend_content)

        return backend_path

    def init_backend(self, stack_dir: str | Path, reconfigure: bool = False) -> str:
        """
        Run terraform init for a stack directory.

        Args:
            stack_dir: Path to the stack's working directory.
            reconfigure: Force reconfiguration of the backend.

        Returns:
            Command output.

        Raises:
            StateError: If terraform init fails.
        """
        cmd = ["terraform", "init"]
        if reconfigure:
            cmd.append("-reconfigure")
        cmd.append("-no-color")

        env = self._get_terraform_env()

        try:
            result = subprocess.run(
                cmd,
                cwd=str(stack_dir),
                capture_output=True,
                text=True,
                timeout=300,
                env=env,
            )
        except subprocess.TimeoutExpired as exc:
            raise StateError(f"terraform init timed out for {stack_dir}") from exc

        if result.returncode != 0:
            raise StateError(
                f"terraform init failed for {stack_dir}:\n{result.stderr}"
            )

        return result.stdout

    def ensure_backend_resources(self) -> None:
        """
        Ensure the S3 bucket and DynamoDB table exist.

        For LocalStack environments this creates the resources directly.
        For real AWS, it validates they exist and raises if not.
        """
        if self._config.s3_endpoint:
            self._create_localstack_resources()
        else:
            self._validate_aws_resources()

    def list_state_keys(self, environment: str | None = None) -> list[str]:
        """
        List all state file keys in the S3 bucket under the configured prefix.

        Args:
            environment: Optional filter to list only a specific environment.

        Returns:
            List of S3 keys.
        """
        import boto3

        s3_kwargs: dict[str, Any] = {"region_name": self._config.region}
        if self._config.s3_endpoint:
            s3_kwargs["endpoint_url"] = self._config.s3_endpoint

        s3 = boto3.client("s3", **s3_kwargs)

        prefix = self._config.key_prefix
        if environment:
            prefix = f"{prefix}/{environment}"

        keys: list[str] = []
        paginator = s3.get_paginator("list_objects_v2")
        for page in paginator.paginate(Bucket=self._config.bucket, Prefix=prefix):
            for obj in page.get("Contents", []):
                if obj["Key"].endswith(".tfstate"):
                    keys.append(obj["Key"])

        return keys

    def get_lock_info(self, stack_name: str, environment: str = "default") -> dict[str, Any] | None:
        """
        Retrieve the current lock info for a stack from DynamoDB.

        Returns the lock info dict or None if not locked.
        """
        import boto3

        dynamodb_kwargs: dict[str, Any] = {"region_name": self._config.region}
        if self._config.dynamodb_endpoint:
            dynamodb_kwargs["endpoint_url"] = self._config.dynamodb_endpoint

        dynamodb = boto3.client("dynamodb", **dynamodb_kwargs)
        backend = self.get_backend_config(stack_name, environment)

        try:
            response = dynamodb.get_item(
                TableName=self._config.dynamodb_table,
                Key={"LockID": {"S": f"{backend.bucket}/{backend.key}"}},
            )
        except dynamodb.exceptions.ResourceNotFoundException:
            return None

        item = response.get("Item")
        if not item or "Info" not in item:
            return None

        return json.loads(item["Info"]["S"])

    def _get_terraform_env(self) -> dict[str, str]:
        """Build environment variables for terraform subprocess calls."""
        env = os.environ.copy()
        if self._config.s3_endpoint:
            env["AWS_ENDPOINT_URL"] = self._config.s3_endpoint
        return env

    def _create_localstack_resources(self) -> None:
        """Create S3 bucket and DynamoDB table on LocalStack."""
        import boto3

        s3 = boto3.client(
            "s3",
            region_name=self._config.region,
            endpoint_url=self._config.s3_endpoint,
        )

        try:
            s3.head_bucket(Bucket=self._config.bucket)
        except Exception:
            create_kwargs: dict[str, Any] = {"Bucket": self._config.bucket}
            if self._config.region != "us-east-1":
                create_kwargs["CreateBucketConfiguration"] = {
                    "LocationConstraint": self._config.region
                }
            s3.create_bucket(**create_kwargs)

        dynamodb = boto3.client(
            "dynamodb",
            region_name=self._config.region,
            endpoint_url=self._config.dynamodb_endpoint,
        )

        try:
            dynamodb.describe_table(TableName=self._config.dynamodb_table)
        except Exception:
            dynamodb.create_table(
                TableName=self._config.dynamodb_table,
                KeySchema=[{"AttributeName": "LockID", "KeyType": "HASH"}],
                AttributeDefinitions=[
                    {"AttributeName": "LockID", "AttributeType": "S"}
                ],
                BillingMode="PAY_PER_REQUEST",
            )

    def _validate_aws_resources(self) -> None:
        """Validate that the S3 bucket and DynamoDB table exist in real AWS."""
        import boto3

        s3 = boto3.client("s3", region_name=self._config.region)
        try:
            s3.head_bucket(Bucket=self._config.bucket)
        except Exception as exc:
            raise StateError(
                f"State bucket '{self._config.bucket}' does not exist or is not accessible: {exc}"
            ) from exc

        dynamodb = boto3.client("dynamodb", region_name=self._config.region)
        try:
            dynamodb.describe_table(TableName=self._config.dynamodb_table)
        except Exception as exc:
            raise StateError(
                f"Lock table '{self._config.dynamodb_table}' does not exist or is not accessible: {exc}"
            ) from exc
