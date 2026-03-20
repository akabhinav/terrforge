# Changelog

All notable changes to the `static-site` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- S3 bucket configured for website hosting with index and error documents
- Server-side encryption (AES256) with bucket key enabled
- Public access block on S3 bucket (access via CloudFront OAI only)
- CloudFront distribution with S3 origin and redirect-to-https
- CloudFront Origin Access Identity for secure S3 access
- Optional ACM certificate with DNS validation for custom domain
- Optional Route53 alias record pointing to CloudFront distribution
- Custom error responses for SPA routing support (403/404 -> index)
- Configurable price class and default root object
- Standard TerraForge module contract (context, feature_flags, outputs)
