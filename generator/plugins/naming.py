"""
TerraForge Naming Convention Plugin.

Generates resource names from context (project-environment-resource_type)
and sanitizes names for AWS constraints.
"""

from __future__ import annotations

import re
from typing import Any, Optional

from generator.parser import ParsedSchema
from generator.plugins import PluginBase


# AWS naming constraints by resource type
AWS_NAME_CONSTRAINTS: dict[str, dict[str, Any]] = {
    "aws_s3_bucket": {
        "max_length": 63,
        "pattern": r"^[a-z0-9][a-z0-9.-]*[a-z0-9]$",
        "separator": "-",
        "lowercase": True,
        "no_underscores": True,
    },
    "aws_iam_role": {
        "max_length": 64,
        "pattern": r"^[\w+=,.@-]+$",
        "separator": "-",
        "lowercase": False,
    },
    "aws_lambda_function": {
        "max_length": 64,
        "pattern": r"^[a-zA-Z0-9_-]+$",
        "separator": "-",
        "lowercase": False,
    },
    "aws_eks_cluster": {
        "max_length": 100,
        "pattern": r"^[a-zA-Z0-9][a-zA-Z0-9_-]*$",
        "separator": "-",
        "lowercase": False,
    },
    "aws_rds_instance": {
        "max_length": 63,
        "pattern": r"^[a-zA-Z][a-zA-Z0-9-]*$",
        "separator": "-",
        "lowercase": True,
        "no_underscores": True,
    },
    "default": {
        "max_length": 256,
        "separator": "-",
        "lowercase": False,
    },
}


class NamingPlugin(PluginBase):
    """
    Generates standardized resource names from context.

    The naming convention is: {project}-{environment}-{resource_type_suffix}

    Names are sanitized according to AWS constraints for the specific
    resource type.
    """

    def __init__(self, pattern: str = "{project}-{environment}-{suffix}"):
        """
        Initialize with a naming pattern.

        Args:
            pattern: Name pattern with {project}, {environment}, {suffix} placeholders.
        """
        self._pattern = pattern

    @property
    def name(self) -> str:
        return "naming"

    @property
    def description(self) -> str:
        return "Generates standardized resource names from context"

    def get_context(self, parsed: ParsedSchema) -> Optional[dict[str, Any]]:
        """
        Build naming context for templates.

        Returns naming locals and helpers.
        """
        resource_type = parsed.resource_type
        constraints = AWS_NAME_CONSTRAINTS.get(
            resource_type, AWS_NAME_CONSTRAINTS["default"]
        )

        suffix = self._extract_suffix(resource_type)

        return {
            "pattern": self._pattern,
            "suffix": suffix,
            "constraints": constraints,
            "name_expression": self._build_name_expression(suffix, constraints),
            "name_locals_block": self._generate_name_locals(suffix, constraints),
            "sanitize_function": self._build_sanitize_expression(constraints),
        }

    def _extract_suffix(self, resource_type: str) -> str:
        """
        Extract a short suffix from the resource type.

        Example: aws_s3_bucket -> s3-bucket, aws_eks_cluster -> eks-cluster
        """
        if not resource_type:
            return "resource"
        # Strip provider prefix (aws_, azurerm_, google_)
        parts = resource_type.split("_", 1)
        if len(parts) > 1:
            suffix = parts[1].replace("_", "-")
        else:
            suffix = resource_type.replace("_", "-")
        return suffix

    def _build_name_expression(self, suffix: str, constraints: dict[str, Any]) -> str:
        """Build the Terraform expression for the resource name."""
        separator = constraints.get("separator", "-")
        max_length = constraints.get("max_length", 256)

        expr = (
            f'substr(lower("${{var.context.project}}{separator}'
            f'${{var.context.environment}}{separator}{suffix}"), 0, {max_length})'
        )

        if constraints.get("lowercase", False):
            return expr
        else:
            return (
                f'substr("${{var.context.project}}{separator}'
                f'${{var.context.environment}}{separator}{suffix}", 0, {max_length})'
            )

    def _generate_name_locals(self, suffix: str, constraints: dict[str, Any]) -> str:
        """Generate the naming locals block content."""
        separator = constraints.get("separator", "-")
        max_length = constraints.get("max_length", 256)
        lowercase = constraints.get("lowercase", False)

        lines = []
        name_parts = (
            f'var.context.project, "{separator}", '
            f'var.context.environment, "{separator}", '
            f'"{suffix}"'
        )

        if lowercase:
            lines.append(
                f"  resource_name = substr(lower(join(\"\", [{name_parts}])), 0, {max_length})"
            )
        else:
            lines.append(
                f"  resource_name = substr(join(\"\", [{name_parts}]), 0, {max_length})"
            )

        # Add a sanitized name that strips invalid characters
        no_underscores = constraints.get("no_underscores", False)
        if no_underscores:
            lines.append(
                '  sanitized_name = replace(local.resource_name, "_", "-")'
            )
        else:
            lines.append("  sanitized_name = local.resource_name")

        return "\n".join(lines)

    def _build_sanitize_expression(self, constraints: dict[str, Any]) -> str:
        """Build a regex-based sanitize expression."""
        pattern = constraints.get("pattern", "")
        if not pattern:
            return "local.resource_name"

        no_underscores = constraints.get("no_underscores", False)
        if no_underscores:
            return 'replace(replace(local.resource_name, "_", "-"), "/[^a-z0-9.-]/", "")'
        return 'replace(local.resource_name, "/[^a-zA-Z0-9_-]/", "")'

    @staticmethod
    def sanitize_name(name: str, resource_type: str = "") -> str:
        """
        Sanitize a name string according to AWS constraints.

        This is a Python-side utility for validating names.

        Args:
            name: The name to sanitize.
            resource_type: Optional resource type for type-specific rules.

        Returns:
            Sanitized name string.
        """
        constraints = AWS_NAME_CONSTRAINTS.get(
            resource_type, AWS_NAME_CONSTRAINTS["default"]
        )

        max_length = constraints.get("max_length", 256)
        separator = constraints.get("separator", "-")

        # Replace underscores if needed
        if constraints.get("no_underscores", False):
            name = name.replace("_", separator)

        # Lowercase if needed
        if constraints.get("lowercase", False):
            name = name.lower()

        # Strip invalid characters
        name = re.sub(r"[^a-zA-Z0-9._-]", "", name)

        # Truncate
        name = name[:max_length]

        # Strip trailing separators
        name = name.strip(".-")

        return name
