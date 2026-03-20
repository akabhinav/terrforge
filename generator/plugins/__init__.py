"""
TerraForge Plugin System.

Plugins extend the code generation pipeline by injecting additional
context, modifying schemas, or generating extra files.
"""

from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any, Optional

from generator.parser import ParsedSchema


class PluginBase(ABC):
    """
    Base class for all TerraForge plugins.

    Plugins can:
    - Provide additional template context via get_context()
    - Generate extra files via generate_files()
    - Modify the parsed schema via pre_process()
    """

    @property
    @abstractmethod
    def name(self) -> str:
        """Unique plugin name."""
        ...

    @property
    def description(self) -> str:
        """Human-readable description of the plugin."""
        return ""

    def get_context(self, parsed: ParsedSchema) -> Optional[dict[str, Any]]:
        """
        Return additional context to inject into templates.

        Args:
            parsed: The parsed schema being rendered.

        Returns:
            Dict of context values, or None if no context to add.
        """
        return None

    def generate_files(self, parsed: ParsedSchema) -> dict[str, str]:
        """
        Generate extra files for the module.

        Args:
            parsed: The parsed schema being rendered.

        Returns:
            Dict mapping filename to file content.
        """
        return {}

    def pre_process(self, parsed: ParsedSchema) -> ParsedSchema:
        """
        Optionally modify the parsed schema before rendering.

        Args:
            parsed: The parsed schema.

        Returns:
            The (possibly modified) parsed schema.
        """
        return parsed


__all__ = ["PluginBase"]
