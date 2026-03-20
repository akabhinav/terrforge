# =============================================================================
# TerraForge Composite Module: vpc-standard
#
# Creates a production-ready VPC with public/private subnets, NAT gateways,
# flow logs, and a locked-down default security group.
#
# LocalStack Compatibility:
#   - VPC, subnets, route tables, internet gateway: Fully supported
#   - NAT Gateway: Supported in LocalStack Pro
#   - VPC Flow Logs: Supported in LocalStack Pro
#   - Use provider_override.tf for LocalStack endpoint configuration
# =============================================================================

# -----------------------------------------------------------------------------
# VPC
# -----------------------------------------------------------------------------
resource "aws_vpc" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  cidr_block           = var.vpc_config.cidr_block
  enable_dns_support   = var.feature_flags.enable_dns_support
  enable_dns_hostnames = var.feature_flags.enable_dns_hostnames

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-vpc"
  })
}

# -----------------------------------------------------------------------------
# Internet Gateway
# -----------------------------------------------------------------------------
resource "aws_internet_gateway" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  vpc_id = aws_vpc.this[0].id

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-igw"
  })
}

# -----------------------------------------------------------------------------
# Public Subnets (one per AZ)
# -----------------------------------------------------------------------------
resource "aws_subnet" "public" {
  count = var.feature_flags.enabled ? local.az_count : 0

  vpc_id                  = aws_vpc.this[0].id
  cidr_block              = var.vpc_config.public_subnet_cidrs[count.index]
  availability_zone       = var.vpc_config.azs[count.index]
  map_public_ip_on_launch = true

  tags = merge(local.common_tags, {
    Name                        = "${local.name_prefix}-public-${var.vpc_config.azs[count.index]}"
    "kubernetes.io/role/elb"    = "1"
    "terrforge:subnet-type"     = "public"
  })
}

# -----------------------------------------------------------------------------
# Private Subnets (one per AZ)
# -----------------------------------------------------------------------------
resource "aws_subnet" "private" {
  count = var.feature_flags.enabled ? local.az_count : 0

  vpc_id            = aws_vpc.this[0].id
  cidr_block        = var.vpc_config.private_subnet_cidrs[count.index]
  availability_zone = var.vpc_config.azs[count.index]

  tags = merge(local.common_tags, {
    Name                                 = "${local.name_prefix}-private-${var.vpc_config.azs[count.index]}"
    "kubernetes.io/role/internal-elb"    = "1"
    "terrforge:subnet-type"              = "private"
  })
}

# -----------------------------------------------------------------------------
# Elastic IPs for NAT Gateways
# -----------------------------------------------------------------------------
resource "aws_eip" "nat" {
  count = var.feature_flags.enabled ? local.nat_gateway_count : 0

  domain = "vpc"

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-nat-eip-${count.index}"
  })

  depends_on = [aws_internet_gateway.this]
}

# -----------------------------------------------------------------------------
# NAT Gateways
# When single_nat_gateway = true, one NAT gateway is created in the first AZ.
# When single_nat_gateway = false, one NAT gateway per AZ for high availability.
# -----------------------------------------------------------------------------
resource "aws_nat_gateway" "this" {
  count = var.feature_flags.enabled ? local.nat_gateway_count : 0

  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-nat-${var.vpc_config.azs[count.index]}"
  })

  depends_on = [aws_internet_gateway.this]
}

# -----------------------------------------------------------------------------
# Public Route Table
# -----------------------------------------------------------------------------
resource "aws_route_table" "public" {
  count = var.feature_flags.enabled ? 1 : 0

  vpc_id = aws_vpc.this[0].id

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-rt-public"
  })
}

resource "aws_route" "public_internet" {
  count = var.feature_flags.enabled ? 1 : 0

  route_table_id         = aws_route_table.public[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this[0].id
}

resource "aws_route_table_association" "public" {
  count = var.feature_flags.enabled ? local.az_count : 0

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public[0].id
}

# -----------------------------------------------------------------------------
# Private Route Tables (one per AZ for isolation)
# -----------------------------------------------------------------------------
resource "aws_route_table" "private" {
  count = var.feature_flags.enabled ? local.az_count : 0

  vpc_id = aws_vpc.this[0].id

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-rt-private-${var.vpc_config.azs[count.index]}"
  })
}

resource "aws_route" "private_nat" {
  count = var.feature_flags.enabled && var.vpc_config.enable_nat_gateway ? local.az_count : 0

  route_table_id         = aws_route_table.private[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id = var.vpc_config.single_nat_gateway ? (
    aws_nat_gateway.this[0].id
  ) : aws_nat_gateway.this[count.index].id
}

resource "aws_route_table_association" "private" {
  count = var.feature_flags.enabled ? local.az_count : 0

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

# -----------------------------------------------------------------------------
# Default Security Group (locked down - no ingress/egress rules)
# This ensures the VPC default SG cannot be used to allow unintended traffic.
# -----------------------------------------------------------------------------
resource "aws_default_security_group" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  vpc_id = aws_vpc.this[0].id

  # No ingress or egress rules - effectively locked down
  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-default-sg-restricted"
  })
}

# -----------------------------------------------------------------------------
# VPC Flow Logs to CloudWatch
# Captures all accepted and rejected traffic for network monitoring and
# security analysis.
# -----------------------------------------------------------------------------
resource "aws_flow_log" "this" {
  count = var.feature_flags.enabled && var.vpc_config.enable_flow_logs ? 1 : 0

  vpc_id               = aws_vpc.this[0].id
  traffic_type         = "ALL"
  iam_role_arn         = aws_iam_role.flow_log[0].arn
  log_destination      = aws_cloudwatch_log_group.flow_log[0].arn
  log_destination_type = "cloud-watch-logs"
  max_aggregation_interval = 60

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-flow-log"
  })
}

resource "aws_cloudwatch_log_group" "flow_log" {
  count = var.feature_flags.enabled && var.vpc_config.enable_flow_logs ? 1 : 0

  name              = "/aws/vpc/flow-log/${local.name_prefix}"
  retention_in_days = var.vpc_config.flow_log_retention

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# IAM Role for VPC Flow Logs
# -----------------------------------------------------------------------------
resource "aws_iam_role" "flow_log" {
  count = var.feature_flags.enabled && var.vpc_config.enable_flow_logs ? 1 : 0

  name = "${local.name_prefix}-vpc-flow-log-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "vpc-flow-logs.amazonaws.com"
        }
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy" "flow_log" {
  count = var.feature_flags.enabled && var.vpc_config.enable_flow_logs ? 1 : 0

  name = "${local.name_prefix}-vpc-flow-log-policy"
  role = aws_iam_role.flow_log[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogGroups",
          "logs:DescribeLogStreams"
        ]
        Effect   = "Allow"
        Resource = "${aws_cloudwatch_log_group.flow_log[0].arn}:*"
      }
    ]
  })
}
