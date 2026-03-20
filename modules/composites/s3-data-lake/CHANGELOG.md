# Changelog

All notable changes to the `s3-data-lake` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- S3 bucket with configurable lifecycle rules (Standard-IA, Glacier, Deep Archive transitions)
- Server-side encryption with KMS (CMK) or AES256
- Versioning with noncurrent version expiration
- Public access block for security hardening
- Bucket policy enforcing TLS transport and server-side encryption
- Access logging to dedicated logging bucket
- S3 Inventory for object metadata reporting
- IAM role and policy for cross-region replication (replication config ready)
- Configurable object expiration and noncurrent version cleanup
- Standard TerraForge module contract (context, feature_flags, outputs)
