# Changelog

All notable changes to the `lambda-api` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- Lambda function with configurable runtime, handler, memory, and timeout
- API Gateway (REST) with proxy integration to Lambda
- API Gateway deployment and stage with automatic redeployment triggers
- Lambda permission for API Gateway invocation
- IAM role for Lambda with basic execution and optional X-Ray policies
- CloudWatch log group with configurable retention
- Placeholder deployment package for initial provisioning
- Support for S3-based or local file deployment packages
- Optional X-Ray tracing, reserved concurrency, and API key protection
- Standard TerraForge module contract (context, feature_flags, outputs)
