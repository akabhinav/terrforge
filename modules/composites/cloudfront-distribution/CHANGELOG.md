# Changelog

All notable changes to the `cloudfront-distribution` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- CloudFront distribution supporting multiple origins (S3 and custom)
- Configurable default cache behavior with TTL, compression, and forwarding
- Custom error responses for SPA and error page handling
- WAF v2 Web ACL with rate limiting, AWS Common Rule Set, and Known Bad Inputs
- Optional ACM certificate creation with DNS validation
- Route53 alias records for custom domain aliases
- Access logging to S3 bucket with encryption
- Configurable viewer protocol policy and price class
- Support for custom origin headers
- IPv6 support
- TLS 1.2 minimum protocol version for custom domains
- Standard TerraForge module contract (context, feature_flags, outputs)
