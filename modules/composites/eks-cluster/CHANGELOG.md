# Changelog

All notable changes to the `eks-cluster` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- EKS cluster with configurable Kubernetes version and endpoint access
- Dynamic managed node groups with configurable instance types, scaling, and taints
- OIDC provider for IAM Roles for Service Accounts (IRSA)
- Core EKS addons: vpc-cni, coredns, kube-proxy
- Optional EBS CSI driver addon
- KMS encryption for Kubernetes secrets
- Cluster IAM role with least-privilege policies
- Node IAM role with required AWS managed policies and SSM access
- Cluster and node security groups with proper inter-communication rules
- Control plane logging (API, audit, authenticator)
- Standard TerraForge module contract (context, feature_flags, outputs)
