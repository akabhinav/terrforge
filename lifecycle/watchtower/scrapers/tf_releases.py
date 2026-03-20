"""
TerraForge Lifecycle Plane - Terraform Release Monitor

Checks hashicorp/terraform GitHub releases, classifies version bumps,
and flags breaking changes extracted from release notes.
"""

from __future__ import annotations

import hashlib
import json
import logging
import re
from datetime import datetime
from typing import Any, Dict, List, Optional, Tuple
from urllib.request import Request, urlopen
from urllib.error import URLError

from lifecycle.watchtower import Change, ChangeSource, Severity
from lifecycle.watchtower.scrapers import BaseScraper

logger = logging.getLogger(__name__)

GITHUB_API = "https://api.github.com"
REPO = "hashicorp/terraform"

_BREAKING_PATTERNS: List[str] = [
    r"(?i)breaking\s+change",
    r"(?i)removed\b",
    r"(?i)backward[s]?\s+incompatible",
    r"(?i)deprecated\b.*removed",
    r"(?i)upgrade\s+guide",
]


class TerraformReleaseScraper(BaseScraper):
    """Monitors hashicorp/terraform GitHub releases."""

    def __init__(
        self,
        github_token: Optional[str] = None,
        per_page: int = 10,
    ) -> None:
        self.github_token = github_token
        self.per_page = per_page

    # ----- public API ------------------------------------------------------

    def scrape(self) -> List[Change]:
        releases = self._fetch_releases()
        changes: List[Change] = []
        for release in releases:
            change = self._release_to_change(release)
            if change is not None:
                changes.append(change)
        logger.info("Terraform releases: %d change(s) from %d release(s)", len(changes), len(releases))
        return changes

    # ----- GitHub API ------------------------------------------------------

    def _fetch_releases(self) -> List[Dict[str, Any]]:
        url = f"{GITHUB_API}/repos/{REPO}/releases?per_page={self.per_page}"
        data = self._get_json(url)
        return data if isinstance(data, list) else []

    def _get_json(self, url: str) -> Any:
        headers: Dict[str, str] = {
            "Accept": "application/vnd.github+json",
            "User-Agent": "TerraForge-Watchtower/1.0",
        }
        if self.github_token:
            headers["Authorization"] = f"Bearer {self.github_token}"
        try:
            req = Request(url, headers=headers)
            with urlopen(req, timeout=30) as resp:
                return json.loads(resp.read())
        except (URLError, OSError, json.JSONDecodeError) as exc:
            logger.error("GitHub API request failed (%s): %s", url, exc)
            return []

    # ----- parsing ---------------------------------------------------------

    def _release_to_change(self, release: Dict[str, Any]) -> Optional[Change]:
        tag: str = release.get("tag_name", "")
        body: str = release.get("body", "") or ""
        html_url: str = release.get("html_url", "")
        prerelease: bool = release.get("prerelease", False)
        published_at: str = release.get("published_at", "")

        version = tag.lstrip("v")
        if not version:
            return None

        bump_type = self._classify_bump(version)
        is_breaking = self._detect_breaking(body)

        # We always track major/minor; only track patch if breaking.
        if bump_type == "patch" and not is_breaking:
            return None

        severity = Severity.CRITICAL if bump_type == "major" else (
            Severity.HIGH if is_breaking else Severity.MEDIUM
        )

        change_id = hashlib.sha256(f"tf-release:{tag}".encode()).hexdigest()[:12]
        published = self._parse_iso(published_at)

        return Change(
            id=change_id,
            source=ChangeSource.TERRAFORM_RELEASE,
            title=f"Terraform {tag} released" + (" [BREAKING]" if is_breaking else ""),
            description=self._summarize_body(body),
            url=html_url,
            published=published,
            affected_services=["terraform"],
            affected_versions=[version],
            is_deprecation=False,
            is_eol=False,
            is_breaking=is_breaking,
            severity=severity,
            raw={"tag": tag, "prerelease": prerelease, "bump_type": bump_type},
        )

    # ----- helpers ---------------------------------------------------------

    @staticmethod
    def _classify_bump(version: str) -> str:
        """Return 'major', 'minor', or 'patch' based on semver."""
        parts = version.split(".")
        if len(parts) < 2:
            return "patch"
        # Heuristic: x.0.0 -> major, x.y.0 -> minor
        try:
            _major, minor, patch = int(parts[0]), int(parts[1]), int(parts[2]) if len(parts) > 2 else 0
        except ValueError:
            return "patch"
        if minor == 0 and patch == 0:
            return "major"
        if patch == 0:
            return "minor"
        return "patch"

    @staticmethod
    def _detect_breaking(body: str) -> bool:
        for pattern in _BREAKING_PATTERNS:
            if re.search(pattern, body):
                return True
        return False

    @staticmethod
    def _summarize_body(body: str, max_len: int = 500) -> str:
        """Return a truncated version of the release notes body."""
        clean = body.strip()
        if len(clean) <= max_len:
            return clean
        return clean[:max_len] + "..."

    @staticmethod
    def _parse_iso(dt_str: str) -> Optional[datetime]:
        if not dt_str:
            return None
        try:
            return datetime.fromisoformat(dt_str.replace("Z", "+00:00"))
        except ValueError:
            return None
