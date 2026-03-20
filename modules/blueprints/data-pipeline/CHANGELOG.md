# Changelog

All notable changes to the `data-pipeline` blueprint will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- Initial release of the data-pipeline blueprint
- S3 data lake with raw/processed/curated layer architecture
- Glue ETL jobs with configurable worker types and scheduling
- Glue crawlers for automatic schema discovery
- Glue Data Catalog databases for table metadata
- Athena workgroup with query result management and cost controls
- Optional Kinesis data streams for real-time ingestion
- Optional JDBC connections for database-to-lake pipelines
- Optional VPC deployment for JDBC connectivity
- Size profiles: small, medium, large, xlarge
- Addon integration points: monitoring, alerting, backup
- Feature flags for data quality checks, Lake Formation, and CloudWatch metrics
