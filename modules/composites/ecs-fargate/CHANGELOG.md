# Changelog

All notable changes to the `ecs-fargate` composite module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-03-20

### Added

- ECS cluster with Container Insights and Fargate/Fargate Spot capacity providers
- ECS service with configurable desired count and deployment configuration
- Task definition supporting multiple containers with awslogs log driver
- Application Load Balancer with HTTP listener and target group
- ALB security group allowing HTTP/HTTPS ingress
- Task security group with ALB-only ingress
- Task execution IAM role for image pulls and log delivery
- Task IAM role with optional ECS Exec (SSM) permissions
- CloudWatch log groups per container with configurable retention
- Optional auto-scaling based on CPU utilization
- Support for ECS Exec command for container debugging
- Standard TerraForge module contract (context, feature_flags, outputs)
