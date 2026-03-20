"""
TerraForge Lifecycle Plane - Watchtower Scrapers

Each scraper implements the ``BaseScraper`` interface so the runner can
invoke them uniformly.
"""

from __future__ import annotations

import abc
from typing import List

from lifecycle.watchtower import Change


class BaseScraper(abc.ABC):
    """Abstract base for all Watchtower scrapers."""

    @abc.abstractmethod
    def scrape(self) -> List[Change]:
        """Fetch external data and return a list of Change objects."""
        ...

    @property
    def name(self) -> str:
        return type(self).__name__


__all__ = ["BaseScraper"]
