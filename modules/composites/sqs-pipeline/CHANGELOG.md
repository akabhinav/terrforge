# Changelog

All notable changes to the `sqs-pipeline` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- SQS queue with configurable visibility timeout and message retention
- Dead letter queue with configurable retention and max receive count
- KMS encryption for both queues with automatic key rotation
- Lambda consumer function with SQS event source mapping
- IAM role with least-privilege SQS and KMS permissions
- CloudWatch log group for Lambda function logs
- Support for FIFO queues with content-based deduplication
- Batch item failure reporting for partial batch processing
- Configurable batching window for cost optimization
- Placeholder deployment package for initial provisioning
- Optional X-Ray tracing support
- Standard TerraForge module contract (context, feature_flags, outputs)
