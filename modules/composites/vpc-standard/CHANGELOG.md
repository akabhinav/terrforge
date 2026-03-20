# Changelog

All notable changes to the `vpc-standard` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- VPC with configurable CIDR block, DNS support, and DNS hostnames
- Public subnets (one per AZ) with auto-assign public IP
- Private subnets (one per AZ)
- Internet gateway for public subnet internet access
- NAT gateway(s) with Elastic IP(s) for private subnet egress
- Support for single NAT gateway (cost-effective) or one per AZ (HA)
- Public route table with internet gateway route
- Private route tables (one per AZ) with NAT gateway route
- VPC flow logs to CloudWatch with configurable retention
- Locked-down default security group (no ingress/egress rules)
- Standard TerraForge module contract (context, feature_flags, outputs)
- Kubernetes-compatible subnet tagging for ELB discovery
