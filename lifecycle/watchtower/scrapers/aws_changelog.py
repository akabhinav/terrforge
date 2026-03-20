"""
TerraForge Lifecycle Plane - AWS Changelog Scraper

Parses the AWS "What's New" RSS feed, filters for deprecation and
end-of-life notices, and returns structured Change objects.
"""

from __future__ import annotations

import hashlib
import logging
import re
import xml.etree.ElementTree as ET
from datetime import datetime
from typing import Dict, List, Optional, Sequence, Set
from urllib.request import Request, urlopen
from urllib.error import URLError

from lifecycle.watchtower import Change, ChangeSource, Severity
from lifecycle.watchtower.scrapers import BaseScraper

logger = logging.getLogger(__name__)

AWS_WHATS_NEW_RSS = "https://aws.amazon.com/about-aws/whats-new/recent/feed/"

# Keywords that signal deprecation or EOL in titles / descriptions.
_DEPRECATION_KEYWORDS: Sequence[str] = (
    "deprecat",
    "end of life",
    "end-of-life",
    "end of support",
    "end-of-support",
    "eol",
    "sunset",
    "retiring",
    "no longer supported",
    "reaching end",
    "migration required",
)

_BREAKING_KEYWORDS: Sequence[str] = (
    "breaking change",
    "incompatible",
    "removed",
    "no longer available",
)

# Map common AWS service tokens to canonical names.
_SERVICE_ALIASES: Dict[str, str] = {
    "eks": "Amazon EKS",
    "rds": "Amazon RDS",
    "lambda": "AWS Lambda",
    "ec2": "Amazon EC2",
    "s3": "Amazon S3",
    "ecs": "Amazon ECS",
    "elasticache": "Amazon ElastiCache",
    "opensearch": "Amazon OpenSearch",
    "msk": "Amazon MSK",
    "dynamodb": "Amazon DynamoDB",
}


class AWSChangelogScraper(BaseScraper):
    """Scrapes the AWS What's New RSS feed for lifecycle-relevant notices."""

    def __init__(
        self,
        feed_url: str = AWS_WHATS_NEW_RSS,
        timeout: int = 30,
    ) -> None:
        self.feed_url = feed_url
        self.timeout = timeout

    # ----- public API ------------------------------------------------------

    def scrape(self) -> List[Change]:
        """Fetch RSS, parse items, and return lifecycle-relevant Changes."""
        xml_bytes = self._fetch_feed()
        if xml_bytes is None:
            return []

        items = self._parse_items(xml_bytes)
        changes: List[Change] = []
        for item in items:
            change = self._item_to_change(item)
            if change is not None:
                changes.append(change)

        logger.info("AWS changelog: %d relevant change(s) from %d item(s)", len(changes), len(items))
        return changes

    # ----- internals -------------------------------------------------------

    def _fetch_feed(self) -> Optional[bytes]:
        """Download the RSS feed; return raw bytes or None on failure."""
        try:
            req = Request(self.feed_url, headers={"User-Agent": "TerraForge-Watchtower/1.0"})
            with urlopen(req, timeout=self.timeout) as resp:
                return resp.read()
        except (URLError, OSError) as exc:
            logger.error("Failed to fetch AWS RSS feed: %s", exc)
            return None

    @staticmethod
    def _parse_items(xml_bytes: bytes) -> List[Dict[str, str]]:
        """Parse RSS XML and return a list of dicts with item fields."""
        try:
            root = ET.fromstring(xml_bytes)
        except ET.ParseError as exc:
            logger.error("Failed to parse RSS XML: %s", exc)
            return []

        items: List[Dict[str, str]] = []
        # Standard RSS 2.0 structure: <rss><channel><item>…
        for item_el in root.iter("item"):
            record: Dict[str, str] = {}
            for child in item_el:
                tag = child.tag.split("}")[-1]  # strip namespace
                record[tag] = (child.text or "").strip()
            items.append(record)
        return items

    def _item_to_change(self, item: Dict[str, str]) -> Optional[Change]:
        """Convert a single RSS item dict to a Change, or None if irrelevant."""
        title = item.get("title", "")
        description = item.get("description", "")
        combined = f"{title} {description}".lower()

        is_deprecation = any(kw in combined for kw in _DEPRECATION_KEYWORDS)
        is_breaking = any(kw in combined for kw in _BREAKING_KEYWORDS)

        if not is_deprecation and not is_breaking:
            return None

        # Deterministic ID based on title + link
        link = item.get("link", "")
        raw_id = f"{title}:{link}"
        change_id = hashlib.sha256(raw_id.encode()).hexdigest()[:12]

        # Extract publish date
        published = self._parse_date(item.get("pubDate", ""))

        # Detect EOL
        is_eol = any(kw in combined for kw in ("end of life", "end-of-life", "eol"))
        eol_date = self._extract_eol_date(combined)

        # Identify affected services
        services = self._extract_services(combined)

        # Identify affected versions
        versions = self._extract_versions(combined)

        severity = Severity.CRITICAL if is_eol else (Severity.HIGH if is_breaking else Severity.MEDIUM)

        return Change(
            id=change_id,
            source=ChangeSource.AWS_CHANGELOG,
            title=title,
            description=description,
            url=link,
            published=published,
            affected_services=services,
            affected_versions=versions,
            is_deprecation=is_deprecation,
            is_eol=is_eol,
            is_breaking=is_breaking,
            eol_date=eol_date,
            severity=severity,
            raw=item,
        )

    # ----- helpers ---------------------------------------------------------

    @staticmethod
    def _parse_date(date_str: str) -> Optional[datetime]:
        """Best-effort RFC-2822 date parsing."""
        if not date_str:
            return None
        # Common RSS date formats
        for fmt in (
            "%a, %d %b %Y %H:%M:%S %z",
            "%a, %d %b %Y %H:%M:%S %Z",
            "%Y-%m-%dT%H:%M:%S%z",
        ):
            try:
                return datetime.strptime(date_str, fmt)
            except ValueError:
                continue
        logger.debug("Could not parse date: %s", date_str)
        return None

    @staticmethod
    def _extract_eol_date(text: str) -> Optional[datetime]:
        """Try to pull a concrete EOL date from free text."""
        # Match patterns like "end of life on January 15, 2025" or "EOL: 2025-03-01"
        patterns = [
            r"(\d{4}-\d{2}-\d{2})",
            r"((?:january|february|march|april|may|june|july|august|september|october|november|december)\s+\d{1,2},?\s+\d{4})",
        ]
        for pat in patterns:
            match = re.search(pat, text, re.IGNORECASE)
            if match:
                raw = match.group(1)
                for fmt in ("%Y-%m-%d", "%B %d, %Y", "%B %d %Y"):
                    try:
                        return datetime.strptime(raw, fmt)
                    except ValueError:
                        continue
        return None

    @staticmethod
    def _extract_services(text: str) -> List[str]:
        """Identify AWS services mentioned in text."""
        found: List[str] = []
        for token, canonical in _SERVICE_ALIASES.items():
            if token in text:
                if canonical not in found:
                    found.append(canonical)
        return found

    @staticmethod
    def _extract_versions(text: str) -> List[str]:
        """Extract semver-like version strings from text."""
        return re.findall(r"\b\d+\.\d+(?:\.\d+)?\b", text)
