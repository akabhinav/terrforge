# Changelog

All notable changes to the `static-site` blueprint will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- Initial release of the static-site blueprint
- Thin wrapper around the static-site composite with addon support
- Route53 hosted zone lookup and DNS alias record creation
- ACM certificate creation with DNS validation
- IPv4 and IPv6 Route53 alias records
- SPA mode support (redirect 404/403 to index.html)
- Size profiles: small, medium, large, xlarge
- Addon integration points: monitoring, alerting
- Feature flags for WAF, access logging, and real-time logs
