"""
TerraForge Tagging Plugin.

Injects standard tagging configuration into generated modules.
Generates a standard_tags local from the context object and merges
with resource-specific tags.
"""

from __future__ import annotations

from typing import Any, Optional

from generator.parser import ParsedSchema
from generator.plugins import PluginBase


# Standard tags that should be present on all resources
DEFAULT_STANDARD_TAGS = [
    "Project",
    "Environment",
    "ManagedBy",
    "Module",
    "Owner",
]


class TaggingPlugin(PluginBase):
    """
    Generates standard tagging locals and merge logic.

    The plugin:
    1. Defines standard_tags local from the context object variables.
    2. Merges standard_tags with resource-specific tags passed via var.tags.
    3. Respects compliance.tags settings in the schema to enforce required tags.
    """

    def __init__(self, standard_tags: Optional[list[str]] = None):
        self._standard_tags = standard_tags or DEFAULT_STANDARD_TAGS

    @property
    def name(self) -> str:
        return "tagging"

    @property
    def description(self) -> str:
        return "Injects standard tagging configuration"

    def get_context(self, parsed: ParsedSchema) -> Optional[dict[str, Any]]:
        """
        Build tagging context for templates.

        Returns context with:
        - standard_tags: dict of tag name -> expression
        - required_tags: list of tag names required by compliance
        - merge_expression: HCL expression for merging tags
        """
        compliance_tags = parsed.compliance.get("tags", [])

        standard_tags = self._build_standard_tags(parsed)
        required_tags = list(set(self._standard_tags) | set(compliance_tags))

        return {
            "standard_tags": standard_tags,
            "required_tags": sorted(required_tags),
            "merge_expression": "merge(local.standard_tags, var.tags)",
            "has_tags": True,
            "tag_locals_block": self._generate_tag_locals(standard_tags),
        }

    def _build_standard_tags(self, parsed: ParsedSchema) -> dict[str, str]:
        """
        Build the standard tags mapping.

        Each tag maps to a Terraform expression referencing the context variable.
        """
        return {
            "Project": "var.context.project",
            "Environment": "var.context.environment",
            "ManagedBy": '"terrforge"',
            "Module": f'"{parsed.name}"',
            "Owner": "var.context.owner",
        }

    def _generate_tag_locals(self, standard_tags: dict[str, str]) -> str:
        """
        Generate the HCL locals block for standard tags.

        Returns:
            String with the standard_tags local definition.
        """
        lines = ["  standard_tags = {"]
        for tag_name, expression in sorted(standard_tags.items()):
            lines.append(f'    {tag_name} = {expression}')
        lines.append("  }")
        return "\n".join(lines)
