"""
TerraForge - LocalStack Integration Tests

Verifies LocalStack connectivity and validates that bootstrapped resources
are present and functional. These tests require a running LocalStack instance.

Run with:
    make test-integration
    # or
    pytest tests/integration/ -m integration -v
"""

from __future__ import annotations

import json
from typing import Any

import pytest
import requests

pytestmark = pytest.mark.integration


# =============================================================================
# Health & Connectivity
# =============================================================================


class TestLocalStackConnectivity:
    """Verify that LocalStack is running and reachable."""

    def test_health_endpoint_responds(self, localstack_endpoint: str) -> None:
        """The LocalStack health endpoint should return HTTP 200."""
        response = requests.get(
            f"{localstack_endpoint}/_localstack/health",
            timeout=10,
        )
        assert response.status_code == 200

    def test_health_reports_services(self, localstack_endpoint: str) -> None:
        """The health response should include service status information."""
        response = requests.get(
            f"{localstack_endpoint}/_localstack/health",
            timeout=10,
        )
        data = response.json()
        assert "services" in data

    def test_s3_service_available(self, localstack_endpoint: str) -> None:
        """The S3 service should be available or running."""
        response = requests.get(
            f"{localstack_endpoint}/_localstack/health",
            timeout=10,
        )
        services = response.json().get("services", {})
        assert services.get("s3") in ("available", "running")

    def test_dynamodb_service_available(self, localstack_endpoint: str) -> None:
        """The DynamoDB service should be available or running."""
        response = requests.get(
            f"{localstack_endpoint}/_localstack/health",
            timeout=10,
        )
        services = response.json().get("services", {})
        assert services.get("dynamodb") in ("available", "running")

    def test_iam_service_available(self, localstack_endpoint: str) -> None:
        """The IAM service should be available or running."""
        response = requests.get(
            f"{localstack_endpoint}/_localstack/health",
            timeout=10,
        )
        services = response.json().get("services", {})
        assert services.get("iam") in ("available", "running")


# =============================================================================
# S3 Operations
# =============================================================================


class TestS3Operations:
    """Verify S3 operations against LocalStack."""

    STATE_BUCKET = "terraforge-state-local"

    def test_state_bucket_exists(self, s3_client: Any) -> None:
        """The bootstrapped state bucket should exist."""
        response = s3_client.list_buckets()
        bucket_names = [b["Name"] for b in response["Buckets"]]
        assert self.STATE_BUCKET in bucket_names

    def test_state_bucket_versioning_enabled(self, s3_client: Any) -> None:
        """The state bucket should have versioning enabled."""
        response = s3_client.get_bucket_versioning(Bucket=self.STATE_BUCKET)
        assert response.get("Status") == "Enabled"

    def test_can_put_and_get_object(self, s3_client: Any) -> None:
        """Should be able to write and read objects from the state bucket."""
        test_key = "_test/integration-test-object.json"
        test_body = json.dumps({"test": True, "source": "integration"})

        # Put object
        s3_client.put_object(
            Bucket=self.STATE_BUCKET,
            Key=test_key,
            Body=test_body,
            ContentType="application/json",
        )

        # Get object
        response = s3_client.get_object(
            Bucket=self.STATE_BUCKET,
            Key=test_key,
        )
        content = response["Body"].read().decode("utf-8")
        assert json.loads(content) == {"test": True, "source": "integration"}

        # Cleanup
        s3_client.delete_object(Bucket=self.STATE_BUCKET, Key=test_key)

    def test_can_create_and_delete_bucket(self, s3_client: Any) -> None:
        """Should be able to create and delete a temporary bucket."""
        bucket_name = "terraforge-integration-test-temp"

        # Create
        s3_client.create_bucket(Bucket=bucket_name)

        # Verify
        response = s3_client.list_buckets()
        bucket_names = [b["Name"] for b in response["Buckets"]]
        assert bucket_name in bucket_names

        # Cleanup
        s3_client.delete_bucket(Bucket=bucket_name)


# =============================================================================
# DynamoDB Operations
# =============================================================================


class TestDynamoDBOperations:
    """Verify DynamoDB operations against LocalStack."""

    LOCK_TABLE = "terraforge-locks"

    def test_lock_table_exists(self, dynamodb_client: Any) -> None:
        """The bootstrapped lock table should exist."""
        response = dynamodb_client.list_tables()
        assert self.LOCK_TABLE in response["TableNames"]

    def test_lock_table_schema(self, dynamodb_client: Any) -> None:
        """The lock table should have the correct schema."""
        response = dynamodb_client.describe_table(TableName=self.LOCK_TABLE)
        table = response["Table"]

        # Check key schema
        key_schema = {ks["AttributeName"]: ks["KeyType"] for ks in table["KeySchema"]}
        assert key_schema == {"LockID": "HASH"}

    def test_can_put_and_get_item(self, dynamodb_client: Any) -> None:
        """Should be able to write and read items from the lock table."""
        test_lock_id = "terraforge/integration-test/lock"

        # Put item
        dynamodb_client.put_item(
            TableName=self.LOCK_TABLE,
            Item={
                "LockID": {"S": test_lock_id},
                "Info": {"S": "integration-test"},
            },
        )

        # Get item
        response = dynamodb_client.get_item(
            TableName=self.LOCK_TABLE,
            Key={"LockID": {"S": test_lock_id}},
        )
        assert "Item" in response
        assert response["Item"]["LockID"]["S"] == test_lock_id
        assert response["Item"]["Info"]["S"] == "integration-test"

        # Cleanup
        dynamodb_client.delete_item(
            TableName=self.LOCK_TABLE,
            Key={"LockID": {"S": test_lock_id}},
        )


# =============================================================================
# VPC / Networking
# =============================================================================


class TestNetworkingOperations:
    """Verify VPC and networking resources in LocalStack."""

    def test_terraforge_vpc_exists(self, ec2_client: Any) -> None:
        """The bootstrapped VPC should exist with the expected tag."""
        response = ec2_client.describe_vpcs(
            Filters=[{"Name": "tag:Name", "Values": ["terraforge-local-vpc"]}]
        )
        vpcs = response.get("Vpcs", [])
        assert len(vpcs) >= 1, "Expected at least one VPC tagged 'terraforge-local-vpc'"

    def test_vpc_has_correct_cidr(self, ec2_client: Any) -> None:
        """The VPC should have the expected CIDR block."""
        response = ec2_client.describe_vpcs(
            Filters=[{"Name": "tag:Name", "Values": ["terraforge-local-vpc"]}]
        )
        vpcs = response.get("Vpcs", [])
        assert len(vpcs) >= 1
        assert vpcs[0]["CidrBlock"] == "10.0.0.0/16"

    def test_subnets_exist(self, ec2_client: Any) -> None:
        """The bootstrapped subnets should exist."""
        # Get VPC ID
        vpc_response = ec2_client.describe_vpcs(
            Filters=[{"Name": "tag:Name", "Values": ["terraforge-local-vpc"]}]
        )
        vpcs = vpc_response.get("Vpcs", [])
        if not vpcs:
            pytest.skip("VPC not found - setup.sh may not have been run")

        vpc_id = vpcs[0]["VpcId"]

        # Get subnets in this VPC
        subnet_response = ec2_client.describe_subnets(
            Filters=[{"Name": "vpc-id", "Values": [vpc_id]}]
        )
        subnets = subnet_response.get("Subnets", [])
        assert len(subnets) >= 4, f"Expected at least 4 subnets, found {len(subnets)}"


# =============================================================================
# SQS Operations
# =============================================================================


class TestSQSOperations:
    """Verify SQS service is functional."""

    def test_can_create_queue(self, sqs_client: Any) -> None:
        """Should be able to create and delete an SQS queue."""
        queue_name = "terraforge-integration-test-queue"

        # Create
        response = sqs_client.create_queue(QueueName=queue_name)
        queue_url = response["QueueUrl"]
        assert queue_url is not None

        # Send message
        sqs_client.send_message(
            QueueUrl=queue_url,
            MessageBody=json.dumps({"test": True}),
        )

        # Receive message
        recv = sqs_client.receive_message(
            QueueUrl=queue_url,
            MaxNumberOfMessages=1,
            WaitTimeSeconds=1,
        )
        messages = recv.get("Messages", [])
        assert len(messages) == 1
        assert json.loads(messages[0]["Body"]) == {"test": True}

        # Cleanup
        sqs_client.delete_queue(QueueUrl=queue_url)


# =============================================================================
# SNS Operations
# =============================================================================


class TestSNSOperations:
    """Verify SNS service is functional."""

    def test_can_create_topic(self, sns_client: Any) -> None:
        """Should be able to create and delete an SNS topic."""
        topic_name = "terraforge-integration-test-topic"

        # Create
        response = sns_client.create_topic(Name=topic_name)
        topic_arn = response["TopicArn"]
        assert topic_arn is not None
        assert topic_name in topic_arn

        # List and verify
        list_response = sns_client.list_topics()
        topic_arns = [t["TopicArn"] for t in list_response["Topics"]]
        assert topic_arn in topic_arns

        # Cleanup
        sns_client.delete_topic(TopicArn=topic_arn)
