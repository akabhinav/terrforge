#!/usr/bin/env bash
###############################################################################
# TerraForge - LocalStack Bootstrap Script
# Sets up initial AWS resources in LocalStack for local development/testing.
# This script is idempotent and safe to run multiple times.
###############################################################################

set -euo pipefail

LOCALSTACK_ENDPOINT="${LOCALSTACK_ENDPOINT:-http://localhost:4566}"
AWS_REGION="${AWS_REGION:-us-east-1}"
STATE_BUCKET="terraforge-state-local"
LOCK_TABLE="terraforge-locks"
VPC_CIDR="10.0.0.0/16"
SUBNET_PUBLIC_CIDR_A="10.0.1.0/24"
SUBNET_PUBLIC_CIDR_B="10.0.2.0/24"
SUBNET_PRIVATE_CIDR_A="10.0.10.0/24"
SUBNET_PRIVATE_CIDR_B="10.0.11.0/24"

AWS_CMD="aws --endpoint-url=${LOCALSTACK_ENDPOINT} --region=${AWS_REGION}"

echo "============================================="
echo "  TerraForge LocalStack Bootstrap"
echo "  Endpoint: ${LOCALSTACK_ENDPOINT}"
echo "  Region:   ${AWS_REGION}"
echo "============================================="

###############################################################################
# S3 State Bucket
###############################################################################
echo ""
echo "--- S3: State Bucket ---"
if ${AWS_CMD} s3api head-bucket --bucket "${STATE_BUCKET}" 2>/dev/null; then
    echo "[OK] Bucket '${STATE_BUCKET}' already exists."
else
    echo "[CREATE] Creating bucket '${STATE_BUCKET}'..."
    ${AWS_CMD} s3api create-bucket \
        --bucket "${STATE_BUCKET}" \
        --region "${AWS_REGION}"

    # Enable versioning
    ${AWS_CMD} s3api put-bucket-versioning \
        --bucket "${STATE_BUCKET}" \
        --versioning-configuration Status=Enabled

    # Enable server-side encryption
    ${AWS_CMD} s3api put-bucket-encryption \
        --bucket "${STATE_BUCKET}" \
        --server-side-encryption-configuration '{
            "Rules": [
                {
                    "ApplyServerSideEncryptionByDefault": {
                        "SSEAlgorithm": "AES256"
                    },
                    "BucketKeyEnabled": true
                }
            ]
        }'

    # Block public access
    ${AWS_CMD} s3api put-public-access-block \
        --bucket "${STATE_BUCKET}" \
        --public-access-block-configuration \
            BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

    echo "[OK] Bucket '${STATE_BUCKET}' created and configured."
fi

###############################################################################
# DynamoDB Lock Table
###############################################################################
echo ""
echo "--- DynamoDB: Lock Table ---"
if ${AWS_CMD} dynamodb describe-table --table-name "${LOCK_TABLE}" >/dev/null 2>&1; then
    echo "[OK] Table '${LOCK_TABLE}' already exists."
else
    echo "[CREATE] Creating table '${LOCK_TABLE}'..."
    ${AWS_CMD} dynamodb create-table \
        --table-name "${LOCK_TABLE}" \
        --attribute-definitions AttributeName=LockID,AttributeType=S \
        --key-schema AttributeName=LockID,KeyType=HASH \
        --billing-mode PAY_PER_REQUEST

    echo "[OK] Table '${LOCK_TABLE}' created."
fi

###############################################################################
# VPC and Networking
###############################################################################
echo ""
echo "--- VPC: Networking Setup ---"

# Check if VPC with our CIDR already exists (tagged for terraforge)
EXISTING_VPC=$(${AWS_CMD} ec2 describe-vpcs \
    --filters "Name=tag:Name,Values=terraforge-local-vpc" \
    --query "Vpcs[0].VpcId" --output text 2>/dev/null || echo "None")

if [ "${EXISTING_VPC}" != "None" ] && [ "${EXISTING_VPC}" != "null" ] && [ -n "${EXISTING_VPC}" ]; then
    echo "[OK] VPC '${EXISTING_VPC}' (terraforge-local-vpc) already exists."
    VPC_ID="${EXISTING_VPC}"
else
    echo "[CREATE] Creating VPC..."
    VPC_ID=$(${AWS_CMD} ec2 create-vpc \
        --cidr-block "${VPC_CIDR}" \
        --query "Vpc.VpcId" --output text)

    ${AWS_CMD} ec2 create-tags \
        --resources "${VPC_ID}" \
        --tags Key=Name,Value=terraforge-local-vpc Key=Project,Value=terraforge Key=Environment,Value=local

    # Enable DNS support
    ${AWS_CMD} ec2 modify-vpc-attribute \
        --vpc-id "${VPC_ID}" \
        --enable-dns-support '{"Value": true}' 2>/dev/null || true

    ${AWS_CMD} ec2 modify-vpc-attribute \
        --vpc-id "${VPC_ID}" \
        --enable-dns-hostnames '{"Value": true}' 2>/dev/null || true

    echo "[OK] VPC '${VPC_ID}' created."

    # Create Internet Gateway
    echo "[CREATE] Creating Internet Gateway..."
    IGW_ID=$(${AWS_CMD} ec2 create-internet-gateway \
        --query "InternetGateway.InternetGatewayId" --output text)

    ${AWS_CMD} ec2 attach-internet-gateway \
        --internet-gateway-id "${IGW_ID}" \
        --vpc-id "${VPC_ID}"

    ${AWS_CMD} ec2 create-tags \
        --resources "${IGW_ID}" \
        --tags Key=Name,Value=terraforge-local-igw Key=Project,Value=terraforge

    echo "[OK] Internet Gateway '${IGW_ID}' attached."

    # Create public subnets
    echo "[CREATE] Creating subnets..."
    PUB_SUBNET_A=$(${AWS_CMD} ec2 create-subnet \
        --vpc-id "${VPC_ID}" \
        --cidr-block "${SUBNET_PUBLIC_CIDR_A}" \
        --availability-zone "${AWS_REGION}a" \
        --query "Subnet.SubnetId" --output text)
    ${AWS_CMD} ec2 create-tags \
        --resources "${PUB_SUBNET_A}" \
        --tags Key=Name,Value=terraforge-public-a Key=Tier,Value=public

    PUB_SUBNET_B=$(${AWS_CMD} ec2 create-subnet \
        --vpc-id "${VPC_ID}" \
        --cidr-block "${SUBNET_PUBLIC_CIDR_B}" \
        --availability-zone "${AWS_REGION}b" \
        --query "Subnet.SubnetId" --output text)
    ${AWS_CMD} ec2 create-tags \
        --resources "${PUB_SUBNET_B}" \
        --tags Key=Name,Value=terraforge-public-b Key=Tier,Value=public

    # Create private subnets
    PRIV_SUBNET_A=$(${AWS_CMD} ec2 create-subnet \
        --vpc-id "${VPC_ID}" \
        --cidr-block "${SUBNET_PRIVATE_CIDR_A}" \
        --availability-zone "${AWS_REGION}a" \
        --query "Subnet.SubnetId" --output text)
    ${AWS_CMD} ec2 create-tags \
        --resources "${PRIV_SUBNET_A}" \
        --tags Key=Name,Value=terraforge-private-a Key=Tier,Value=private

    PRIV_SUBNET_B=$(${AWS_CMD} ec2 create-subnet \
        --vpc-id "${VPC_ID}" \
        --cidr-block "${SUBNET_PRIVATE_CIDR_B}" \
        --availability-zone "${AWS_REGION}b" \
        --query "Subnet.SubnetId" --output text)
    ${AWS_CMD} ec2 create-tags \
        --resources "${PRIV_SUBNET_B}" \
        --tags Key=Name,Value=terraforge-private-b Key=Tier,Value=private

    echo "[OK] Subnets created: ${PUB_SUBNET_A}, ${PUB_SUBNET_B}, ${PRIV_SUBNET_A}, ${PRIV_SUBNET_B}"
fi

###############################################################################
# Summary
###############################################################################
echo ""
echo "============================================="
echo "  Bootstrap Complete"
echo "============================================="
echo "  State Bucket:  s3://${STATE_BUCKET}"
echo "  Lock Table:    ${LOCK_TABLE}"
echo "  VPC:           ${VPC_ID:-already existed}"
echo "============================================="
