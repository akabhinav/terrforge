# Changelog

All notable changes to the `rds-aurora` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- Aurora cluster supporting aurora-postgresql and aurora-mysql engines
- Configurable Aurora instances with count-based scaling
- DB subnet group for multi-AZ deployment
- Cluster and instance parameter groups
- KMS key for encryption at rest with automatic key rotation
- Security group with configurable CIDR and security group ingress rules
- Enhanced monitoring with dedicated IAM role
- Performance Insights support
- IAM database authentication support
- Master password auto-generation and storage in Secrets Manager
- Configurable backup retention and backup window
- Deletion protection and final snapshot configuration
- Standard TerraForge module contract (context, feature_flags, outputs)
