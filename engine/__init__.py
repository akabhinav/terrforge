"""
TerraForge Resolution Engine.

Resolves declarative stack definitions into fully concrete Terraform workspaces
by running a multi-step pipeline: parse, merge, validate, resolve, and generate.
"""

__version__ = "0.1.0"

from engine.resolver import ResolutionEngine
from engine.channel_resolver import ChannelResolver
from engine.size_resolver import SizeResolver
from engine.addon_resolver import AddonResolver
from engine.workspace_generator import WorkspaceGenerator
from engine.validator import SchemaValidator

__all__ = [
    "__version__",
    "ResolutionEngine",
    "ChannelResolver",
    "SizeResolver",
    "AddonResolver",
    "WorkspaceGenerator",
    "SchemaValidator",
]
