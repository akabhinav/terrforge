"""
TerraForge Lifecycle Plane - endoflife.date API Client

Queries the endoflife.date API for tracked products (EKS, RDS PostgreSQL,
Lambda runtimes, etc.), diffs against current lifecycle manifests, and
detects new or updated EOL dates.
"""

from __future__ import annotations

import hashlib
import json
import logging
from datetime import datetime, date
from pathlib import Path
from typing import Any, Dict, List, Optional
from urllib.request import Request, urlopen
from urllib.error import URLError

from lifecycle.watchtower import Change, ChangeSource, Severity
from lifecycle.watchtower.scrapers import BaseScraper

logger = logging.getLogger(__name__)

ENDOFLIFE_API_BASE = "https://endoflife.date/api"

# Products we track and their canonical service names.
TRACKED_PRODUCTS: Dict[str, str] = {
    "amazon-eks": "Amazon EKS",
    "amazon-rds-postgresql": "Amazon RDS PostgreSQL",
    "aws-lambda": "AWS Lambda",
    "amazon-rds-mysql": "Amazon RDS MySQL",
    "amazon-linux": "Amazon Linux",
}


class EndOfLifeAPIScraper(BaseScraper):
    """Queries endoflife.date for tracked AWS-adjacent products."""

    def __init__(
        self,
        manifest_dir: Optional[Path] = None,
        products: Optional[Dict[str, str]] = None,
        timeout: int = 30,
    ) -> None:
        self.manifest_dir = manifest_dir or Path(".terrforge/lifecycle/eol")
        self.products = products or TRACKED_PRODUCTS
        self.timeout = timeout

    # ----- public API ------------------------------------------------------

    def scrape(self) -> List[Change]:
        changes: List[Change] = []
        for product_slug, service_name in self.products.items():
            try:
                cycles = self._fetch_cycles(product_slug)
                if not cycles:
                    continue
                cached = self._load_cached(product_slug)
                new_or_updated = self._diff_cycles(cycles, cached)
                for cycle in new_or_updated:
                    change = self._cycle_to_change(product_slug, service_name, cycle)
                    if change is not None:
                        changes.append(change)
                # Update cache
                self._save_cached(product_slug, cycles)
            except Exception:
                logger.exception("endoflife.date scrape failed for %s", product_slug)
        logger.info("endoflife.date: %d change(s)", len(changes))
        return changes

    # ----- API calls -------------------------------------------------------

    def _fetch_cycles(self, product: str) -> List[Dict[str, Any]]:
        url = f"{ENDOFLIFE_API_BASE}/{product}.json"
        try:
            req = Request(url, headers={
                "User-Agent": "TerraForge-Watchtower/1.0",
                "Accept": "application/json",
            })
            with urlopen(req, timeout=self.timeout) as resp:
                data = json.loads(resp.read())
                return data if isinstance(data, list) else []
        except (URLError, OSError, json.JSONDecodeError) as exc:
            logger.error("endoflife.date request failed for %s: %s", product, exc)
            return []

    # ----- caching / diff --------------------------------------------------

    def _cache_path(self, product: str) -> Path:
        return self.manifest_dir / f"{product}.json"

    def _load_cached(self, product: str) -> Dict[str, Dict[str, Any]]:
        path = self._cache_path(product)
        if not path.exists():
            return {}
        try:
            data = json.loads(path.read_text())
            return {str(c.get("cycle", "")): c for c in data}
        except (json.JSONDecodeError, TypeError):
            return {}

    def _save_cached(self, product: str, cycles: List[Dict[str, Any]]) -> None:
        self.manifest_dir.mkdir(parents=True, exist_ok=True)
        self._cache_path(product).write_text(json.dumps(cycles, indent=2, default=str))

    @staticmethod
    def _diff_cycles(
        fresh: List[Dict[str, Any]],
        cached: Dict[str, Dict[str, Any]],
    ) -> List[Dict[str, Any]]:
        """Return cycles that are new or have changed EOL/support dates."""
        changed: List[Dict[str, Any]] = []
        for cycle in fresh:
            cycle_id = str(cycle.get("cycle", ""))
            old = cached.get(cycle_id)
            if old is None:
                changed.append(cycle)
                continue
            # Detect meaningful field changes
            for field in ("eol", "support", "lts", "latest"):
                if str(cycle.get(field, "")) != str(old.get(field, "")):
                    changed.append(cycle)
                    break
        return changed

    # ----- conversion ------------------------------------------------------

    def _cycle_to_change(
        self,
        product_slug: str,
        service_name: str,
        cycle: Dict[str, Any],
    ) -> Optional[Change]:
        cycle_id = str(cycle.get("cycle", ""))
        eol_raw = cycle.get("eol")
        eol_date = self._parse_date(eol_raw)

        # Determine if this is actively EOL
        is_eol = False
        if isinstance(eol_raw, bool):
            is_eol = eol_raw
        elif eol_date and eol_date <= datetime.utcnow():
            is_eol = True

        days_until_eol: Optional[int] = None
        if eol_date and not is_eol:
            days_until_eol = (eol_date - datetime.utcnow()).days

        severity = self._compute_severity(is_eol, days_until_eol)

        title = f"{service_name} {cycle_id}"
        if is_eol:
            title += " has reached end of life"
        elif eol_date:
            title += f" EOL on {eol_date.strftime('%Y-%m-%d')}"

        change_id = hashlib.sha256(f"eol:{product_slug}:{cycle_id}:{eol_raw}".encode()).hexdigest()[:12]

        return Change(
            id=change_id,
            source=ChangeSource.ENDOFLIFE_API,
            title=title,
            description=self._build_description(service_name, cycle),
            url=f"https://endoflife.date/{product_slug}",
            published=datetime.utcnow(),
            affected_services=[service_name],
            affected_versions=[cycle_id],
            is_deprecation=False,
            is_eol=is_eol,
            is_breaking=False,
            eol_date=eol_date,
            severity=severity,
            raw=cycle,
        )

    @staticmethod
    def _compute_severity(is_eol: bool, days_until: Optional[int]) -> Severity:
        if is_eol:
            return Severity.CRITICAL
        if days_until is not None:
            if days_until <= 30:
                return Severity.CRITICAL
            if days_until <= 90:
                return Severity.HIGH
            if days_until <= 180:
                return Severity.MEDIUM
        return Severity.LOW

    @staticmethod
    def _build_description(service_name: str, cycle: Dict[str, Any]) -> str:
        lines = [f"Product: {service_name}", f"Cycle: {cycle.get('cycle', 'N/A')}"]
        for field, label in [
            ("latest", "Latest version"),
            ("eol", "End of life"),
            ("support", "Active support until"),
            ("lts", "LTS"),
        ]:
            val = cycle.get(field)
            if val is not None:
                lines.append(f"{label}: {val}")
        return "\n".join(lines)

    @staticmethod
    def _parse_date(value: Any) -> Optional[datetime]:
        if isinstance(value, bool) or value is None:
            return None
        if isinstance(value, date) and not isinstance(value, datetime):
            return datetime(value.year, value.month, value.day)
        if isinstance(value, str):
            for fmt in ("%Y-%m-%d", "%Y-%m-%dT%H:%M:%S"):
                try:
                    return datetime.strptime(value, fmt)
                except ValueError:
                    continue
        return None
