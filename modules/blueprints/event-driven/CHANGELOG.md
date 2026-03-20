# Changelog

All notable changes to the `event-driven` blueprint will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- Initial release of the event-driven blueprint
- Multiple SQS queue support with dedicated Lambda consumers
- API Gateway HTTP API with per-route Lambda handlers
- DynamoDB tables with configurable billing modes
- Optional VPC deployment for Lambda functions
- Dead-letter queue (DLQ) support for all queues
- Size profiles: small, medium, large, xlarge
- Addon integration points: monitoring, alerting, secrets
- Feature flags for X-Ray tracing, Lambda Insights, and API access logs
- Automatic environment variable injection for queue URLs and table names
