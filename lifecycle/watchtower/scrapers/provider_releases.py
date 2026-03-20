"""
TerraForge Lifecycle Plane - AWS Provider Release Monitor

Checks hashicorp/terraform-provider-aws GitHub releases, tracking new
resources, deprecations, and breaking changes.
"""

from __future__ import annotations

import hashlib
import json
import logging
import re
from datetime import datetime
from typing import Any, Dict, List, Optional
from urllib.request import Request, urlopen
from urllib.error import URLError

from lifecycle.watchtower import Change, ChangeSource, Severity
from lifecycle.watchtower.scrapers import BaseScraper

logger = logging.getLogger(__name__)

GITHUB_API = "https://api.github.com"
REPO = "hashicorp/terraform-provider-aws"

_SECTION_HEADERS = re.compile(
    r"^#+\s*(BREAKING\s+CHANGES?|DEPRECATIONS?|NEW\s+RESOURCES?|BUG\s+FIXES?|ENHANCEMENTS?|NOTES?)",
    re.IGNORECASE | re.MULTILINE,
)


class ProviderReleaseScraper(BaseScraper):
    """Monitors hashicorp/terraform-provider-aws releases."""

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
        logger.info(
            "Provider releases: %d change(s) from %d release(s)",
            len(changes), len(releases),
        )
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
        published_at: str = release.get("published_at", "")

        version = tag.lstrip("v")
        if not version:
            return None

        sections = self._parse_sections(body)
        has_breaking = bool(sections.get("breaking_changes"))
        has_deprecations = bool(sections.get("deprecations"))
        new_resources = sections.get("new_resources", [])

        # Skip unremarkable patch releases
        if not has_breaking and not has_deprecations and not new_resources:
            return None

        severity = Severity.HIGH if has_breaking else (
            Severity.MEDIUM if has_deprecations else Severity.LOW
        )

        change_id = hashlib.sha256(f"provider-aws:{tag}".encode()).hexdigest()[:12]
        published = self._parse_iso(published_at)

        title_parts = [f"terraform-provider-aws {tag}"]
        if has_breaking:
            title_parts.append("[BREAKING]")
        if has_deprecations:
            title_parts.append("[DEPRECATIONS]")
        if new_resources:
            title_parts.append(f"[+{len(new_resources)} resources]")

        affected_services = self._extract_affected_services(body)

        return Change(
            id=change_id,
            source=ChangeSource.PROVIDER_RELEASE,
            title=" ".join(title_parts),
            description=self._build_description(sections),
            url=html_url,
            published=published,
            affected_services=affected_services,
            affected_versions=[version],
            is_deprecation=has_deprecations,
            is_eol=False,
            is_breaking=has_breaking,
            severity=severity,
            raw={
                "tag": tag,
                "breaking_changes": sections.get("breaking_changes", []),
                "deprecations": sections.get("deprecations", []),
                "new_resources": new_resources,
            },
        )

    @staticmethod
    def _parse_sections(body: str) -> Dict[str, List[str]]:
        """Parse release notes into categorised bullet lists."""
        result: Dict[str, List[str]] = {
            "breaking_changes": [],
            "deprecations": [],
            "new_resources": [],
            "enhancements": [],
            "bug_fixes": [],
            "notes": [],
        }

        current_section: Optional[str] = None
        for line in body.splitlines():
            header_match = _SECTION_HEADERS.match(line)
            if header_match:
                header_text = header_match.group(1).lower().replace(" ", "_")
                if "breaking" in header_text:
                    current_section = "breaking_changes"
                elif "deprecat" in header_text:
                    current_section = "deprecations"
                elif "new" in header_text and "resource" in header_text:
                    current_section = "new_resources"
                elif "enhancement" in header_text:
                    current_section = "enhancements"
                elif "bug" in header_text:
                    current_section = "bug_fixes"
                else:
                    current_section = "notes"
                continue

            if current_section and line.strip().startswith(("*", "-", "+")):
                bullet = line.strip().lstrip("*-+ ").strip()
                if bullet:
                    result[current_section].append(bullet)

        return result

    @staticmethod
    def _build_description(sections: Dict[str, List[str]]) -> str:
        parts: List[str] = []
        for label, key in [
            ("Breaking changes", "breaking_changes"),
            ("Deprecations", "deprecations"),
            ("New resources", "new_resources"),
        ]:
            items = sections.get(key, [])
            if items:
                parts.append(f"{label}:")
                for item in items[:10]:  # cap for readability
                    parts.append(f"  - {item}")
        return "\n".join(parts) if parts else "No notable changes."

    @staticmethod
    def _extract_affected_services(body: str) -> List[str]:
        """Pull out `aws_<service>_` resource prefixes mentioned in the body."""
        matches = re.findall(r"aws_([a-z0-9]+)_", body.lower())
        unique = list(dict.fromkeys(matches))  # preserve order, dedupe
        return [f"aws_{svc}" for svc in unique[:20]]

    @staticmethod
    def _parse_iso(dt_str: str) -> Optional[datetime]:
        if not dt_str:
            return None
        try:
            return datetime.fromisoformat(dt_str.replace("Z", "+00:00"))
        except ValueError:
            return None
