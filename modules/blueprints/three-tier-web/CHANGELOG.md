# Changelog

All notable changes to the `three-tier-web` blueprint will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- Initial release of the three-tier-web blueprint
- VPC networking layer with public, private, and database subnets
- Compute layer supporting both ECS Fargate and EKS
- Database layer with RDS Aurora (PostgreSQL and MySQL engines)
- CDN layer with CloudFront distribution
- Size profiles: small, medium, large, xlarge
- Addon integration points: monitoring, alerting, secrets, backup
- Feature flags for WAF, service mesh, container insights, and more
- Environment-aware defaults (deletion protection, backup retention)
- Automatic wiring of outputs between composite layers
