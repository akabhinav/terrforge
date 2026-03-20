# =============================================================================
# TerraForge Composite Module: eks-cluster
# Input Variables
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract: context
# -----------------------------------------------------------------------------
variable "context" {
  description = "TerraForge context object for consistent naming and tagging."
  type = object({
    namespace   = string
    environment = string
    name        = string
    tags        = optional(map(string), {})
  })

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.context.namespace))
    error_message = "context.namespace must contain only lowercase alphanumeric characters and hyphens."
  }
}

# -----------------------------------------------------------------------------
# EKS Configuration
# -----------------------------------------------------------------------------
variable "eks_config" {
  description = "Configuration for the EKS cluster and managed node groups."
  type = object({
    cluster_name       = optional(string, "")
    kubernetes_version = optional(string, "1.29")
    node_groups = list(object({
      name           = string
      instance_types = optional(list(string), ["t3.medium"])
      desired_size   = optional(number, 2)
      min_size       = optional(number, 1)
      max_size       = optional(number, 4)
      disk_size      = optional(number, 50)
      capacity_type  = optional(string, "ON_DEMAND")
      labels         = optional(map(string), {})
      taints = optional(list(object({
        key    = string
        value  = string
        effect = string
      })), [])
    }))
    enable_irsa           = optional(bool, true)
    enable_alb_controller = optional(bool, false)
    enable_ebs_csi        = optional(bool, true)
    addons                = optional(list(string), [])
  })

  validation {
    condition     = can(regex("^1\\.(2[7-9]|3[0-9])$", var.eks_config.kubernetes_version))
    error_message = "eks_config.kubernetes_version must be a supported EKS version (1.27+)."
  }

  validation {
    condition     = length(var.eks_config.node_groups) > 0
    error_message = "At least one node group must be defined."
  }
}

# -----------------------------------------------------------------------------
# VPC References
# -----------------------------------------------------------------------------
variable "vpc_id" {
  description = "The ID of the VPC where the EKS cluster will be deployed."
  type        = string
}

variable "subnet_ids" {
  description = "List of subnet IDs for the EKS cluster and node groups."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "At least 2 subnet IDs are required for EKS (multi-AZ)."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled                    = optional(bool, true)
    enable_cluster_encryption  = optional(bool, true)
    enable_endpoint_private    = optional(bool, true)
    enable_endpoint_public     = optional(bool, true)
    enable_cluster_log_types   = optional(list(string), ["api", "audit", "authenticator"])
  })
  default = {}
}
