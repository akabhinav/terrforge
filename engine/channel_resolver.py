"""
TerraForge Channel Resolver.

Resolves symbolic channel names (``stable``, ``lts``, ``latest``) to
concrete version strings by reading lifecycle channel YAML definitions.

Channel YAML files live under ``lifecycle/channels/`` and follow this
structure::

    service: eks
    channels:
      stable: "1.29"
      lts: "1.28"
      latest: "1.30"
    pins:
      - version: "1.28"
        reason: "Compliance freeze"
        expires: "2026-06-01"
"""

from __future__ import annotations

import logging
from datetime import date, datetime
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Optional

import yaml

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Data classes
# ---------------------------------------------------------------------------

@dataclass
class VersionPin:
    """A version pin with an optional expiry date."""

    version: str
    reason: str = ""
    expires: Optional[date] = None

    @property
    def is_expired(self) -> bool:
        """Return True if the pin has expired relative to today."""
        if self.expires is None:
            return False
        return date.today() > self.expires


@dataclass
class ChannelDefinition:
    """Parsed channel definition for a single service."""

    service: str
    channels: dict[str, str] = field(default_factory=dict)
    pins: list[VersionPin] = field(default_factory=list)


# ---------------------------------------------------------------------------
# Exceptions
# ---------------------------------------------------------------------------

class ChannelResolutionError(Exception):
    """Raised when a channel cannot be resolved to a concrete version."""


class VersionPinExpiredWarning(UserWarning):
    """Warning emitted when a version pin has expired."""


# ---------------------------------------------------------------------------
# Resolver
# ---------------------------------------------------------------------------

WELL_KNOWN_CHANNELS = {"stable", "lts", "latest", "current", "edge"}


class ChannelResolver:
    """Resolves channel names to concrete version strings.

    Parameters
    ----------
    channels_dir:
        Directory containing per-service channel YAML files.
    reference_date:
        Override for "today" -- used for deterministic testing of
        pin-expiry logic.
    """

    def __init__(
        self,
        channels_dir: str | Path,
        reference_date: Optional[date] = None,
    ) -> None:
        self.channels_dir = Path(channels_dir)
        self.reference_date = reference_date
        self._cache: dict[str, ChannelDefinition] = {}

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    def resolve(
        self,
        service: str,
        channel_or_version: str,
        default_channel: str = "stable",
    ) -> str:
        """Resolve a channel name or version string.

        If *channel_or_version* is a well-known channel name (e.g.
        ``stable``), look it up in the channel YAML for *service*.

        If it looks like a concrete version (contains digits and dots),
        it is returned as-is after checking for active version pins.

        Parameters
        ----------
        service:
            Service identifier (e.g. ``eks``, ``aurora-postgresql``).
        channel_or_version:
            Either a channel name or a literal version string.
        default_channel:
            Fallback channel when *channel_or_version* is empty.

        Returns
        -------
        str
            Concrete version string.

        Raises
        ------
        ChannelResolutionError
            If the channel cannot be resolved.
        """
        if not channel_or_version:
            channel_or_version = default_channel

        normalized = channel_or_version.strip().lower()

        # If it looks like a concrete version, validate pin status and return.
        if self._looks_like_version(normalized):
            self._check_pin(service, normalized)
            return channel_or_version

        # Otherwise treat as a channel name.
        defn = self._load_channel_definition(service)

        if defn is None:
            # No channel file; if the value is a well-known channel name
            # we cannot resolve it.
            if normalized in WELL_KNOWN_CHANNELS:
                raise ChannelResolutionError(
                    f"No channel definition found for service '{service}'; "
                    f"cannot resolve channel '{normalized}'"
                )
            # Assume it is a literal version string.
            return channel_or_version

        version = defn.channels.get(normalized)
        if version is None:
            raise ChannelResolutionError(
                f"Channel '{normalized}' is not defined for service '{service}'. "
                f"Available channels: {list(defn.channels.keys())}"
            )

        logger.info(
            "Resolved channel '%s' for service '%s' -> version '%s'",
            normalized, service, version,
        )
        return version

    def list_channels(self, service: str) -> dict[str, str]:
        """Return all available channels for a service.

        Returns
        -------
        dict[str, str]
            Mapping of channel name to version.
        """
        defn = self._load_channel_definition(service)
        if defn is None:
            return {}
        return dict(defn.channels)

    def get_active_pins(self, service: str) -> list[VersionPin]:
        """Return all non-expired pins for a service."""
        defn = self._load_channel_definition(service)
        if defn is None:
            return []
        ref = self.reference_date or date.today()
        return [
            pin for pin in defn.pins
            if pin.expires is None or pin.expires >= ref
        ]

    # ------------------------------------------------------------------
    # Internal
    # ------------------------------------------------------------------

    def _load_channel_definition(self, service: str) -> Optional[ChannelDefinition]:
        """Load and cache a channel YAML for *service*."""
        if service in self._cache:
            return self._cache[service]

        # Try common file-name patterns.
        candidates = [
            self.channels_dir / f"{service}.yaml",
            self.channels_dir / f"{service}.yml",
            self.channels_dir / f"{service.replace('-', '_')}.yaml",
        ]
        path: Optional[Path] = None
        for candidate in candidates:
            if candidate.is_file():
                path = candidate
                break

        if path is None:
            self._cache[service] = None  # type: ignore[assignment]
            return None

        try:
            raw = self._load_yaml(path)
        except Exception as exc:
            raise ChannelResolutionError(
                f"Failed to read channel file {path}: {exc}"
            ) from exc

        pins = []
        for pin_raw in raw.get("pins", []):
            expires = pin_raw.get("expires")
            if isinstance(expires, str):
                expires = datetime.strptime(expires, "%Y-%m-%d").date()
            elif isinstance(expires, datetime):
                expires = expires.date()
            pins.append(VersionPin(
                version=str(pin_raw.get("version", "")),
                reason=pin_raw.get("reason", ""),
                expires=expires,
            ))

        defn = ChannelDefinition(
            service=raw.get("service", service),
            channels=raw.get("channels", {}),
            pins=pins,
        )
        self._cache[service] = defn
        return defn

    def _check_pin(self, service: str, version: str) -> None:
        """Warn if a version pin has expired."""
        defn = self._load_channel_definition(service)
        if defn is None:
            return
        ref = self.reference_date or date.today()
        for pin in defn.pins:
            if pin.version == version and pin.expires and pin.expires < ref:
                logger.warning(
                    "Version pin for %s %s expired on %s: %s",
                    service, version, pin.expires, pin.reason,
                )

    @staticmethod
    def _looks_like_version(value: str) -> bool:
        """Heuristic: return True if *value* looks like a semver/version."""
        if not value:
            return False
        # Contains at least one digit and a dot, or is purely numeric.
        if any(ch.isdigit() for ch in value) and ("." in value or value.replace(".", "").isdigit()):
            return True
        return False

    @staticmethod
    def _load_yaml(path: Path) -> dict[str, Any]:
        """Load a YAML file and return its content as a dict."""
        with open(path, "r", encoding="utf-8") as fh:
            data = yaml.safe_load(fh)
        if not isinstance(data, dict):
            raise ChannelResolutionError(f"Expected mapping at top level in {path}")
        return data
