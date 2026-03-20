# Changelog

All notable changes to the `dynamodb-table` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- DynamoDB table with configurable hash key, optional range key, and key types
- Support for PAY_PER_REQUEST and PROVISIONED billing modes
- Global Secondary Indexes (GSIs) with dynamic attribute definitions
- Application Auto Scaling for table and GSI read/write capacity
- Point-in-time recovery (PITR) for data protection
- KMS encryption with customer-managed key and automatic key rotation
- TTL attribute configuration
- DynamoDB Streams support with configurable view type
- Deletion protection to prevent accidental table removal
- Standard TerraForge module contract (context, feature_flags, outputs)
