# Changelog

All notable changes to the `ml-training` blueprint will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- Initial release of the ml-training blueprint
- VPC networking for SageMaker resource isolation
- S3 data lake with data, models, experiments, and logs layers
- SageMaker notebook instance for interactive development
- SageMaker endpoint configuration and deployment (optional)
- EFS file system with mount targets for shared data (optional)
- SageMaker IAM role with S3 and EFS access policies
- Security groups for SageMaker and EFS with intra-group rules
- Size profiles: small (CPU), medium (single GPU), large (multi-GPU), xlarge (distributed)
- Addon integration points: monitoring, alerting, backup
- Feature flags for model registry, experiment tracking, and data capture
