"""Parses and classifies imported transactions with the rules in CLASSIFY_RULES:
rewrites raw bank descriptions, fills in missing counterparties, sets categories
and tags. Only uncategorized transactions are touched, so manual edits stick."""

import argparse
import json
import os
import re
import sys
import tomllib
import urllib.request
from collections import Counter
from collections.abc import Iterator
from dataclasses import dataclass
from datetime import UTC, date, datetime, timedelta
from pathlib import Path

FIREFLY_URL = os.environ.get("FIREFLY_URL", "http://localhost")
RULES_FILE = Path(
    os.environ.get("CLASSIFY_RULES", Path(__file__).with_name("classify-rules.toml"))
)
# Covers late-booked transactions and rules added since
LOOKBACK_DAYS = 60
# Keeps the raw description once rewritten; also marks it as already parsed
ORIGINAL_PREFIX = "Original description: "
COUNTERPARTY_SIDE = {"withdrawal": "destination", "deposit": "source"}


def today() -> date:
    # In the local timezone, like Firefly III's dates
    return datetime.now(UTC).astimezone().date()


@dataclass
class Rule:
    pattern: re.Pattern[str]
    category: str | None
    tags: list[str]
    type: str | None


def load_rules(path: Path) -> tuple[list[re.Pattern[str]], list[Rule]]:
    data = tomllib.loads(path.read_text())
    parsers = [re.compile(p["pattern"], re.IGNORECASE) for p in data.get("parser", [])]
    for parser in parsers:
        if not {"desc", "payee"} & parser.groupindex.keys():
            msg = f"parser needs a `desc` or `payee` group: {parser.pattern}"
            raise ValueError(msg)
    rules = [
        Rule(
            pattern=re.compile(r["match"], re.IGNORECASE),
            category=r.get("category"),
            tags=r.get("tags", []),
            type=r.get("type"),
        )
        for r in data.get("rule", [])
    ]
    return parsers, rules


def is_placeholder(name: str) -> bool:
    # Firefly III's "(no name)", the importer's "(unknown source)", ...
    return not name or name.startswith("(")


def plan(
    split: dict, parsers: list[re.Pattern[str]], rules: list[Rule]
) -> dict[str, object]:
    """Changes to apply to an uncategorized split."""
    changes: dict[str, object] = {}
    description = split["description"]
    notes = split.get("notes") or ""
    side = COUNTERPARTY_SIDE.get(split["type"])
    counterparty = (side and split.get(f"{side}_name")) or ""

    if ORIGINAL_PREFIX in notes:
        raw = notes.split(ORIGINAL_PREFIX, 1)[1].splitlines()[0]
    else:
        raw = description
        for parser in parsers:
            if match := parser.search(description):
                groups = {k: v.strip() for k, v in match.groupdict().items() if v}
                payee = groups.get("payee")
                if (new := groups.get("desc") or payee) and new != description:
                    description = changes["description"] = new
                    changes["notes"] = f"{notes}\n\n{ORIGINAL_PREFIX}{raw}".strip()
                if payee and side and is_placeholder(counterparty):
                    counterparty = changes[f"{side}_name"] = payee
                break

    text = f"{description}\n{counterparty}\n{raw}"
    for rule in rules:
        if rule.type in (None, split["type"]) and rule.pattern.search(text):
            if rule.category:
                changes["category_name"] = rule.category
            if new_tags := [t for t in rule.tags if t not in split["tags"]]:
                changes["tags"] = [*split["tags"], *new_tags]
            break
    return changes


class Firefly:
    def __init__(self, url: str, token: str) -> None:
        self.url = url.rstrip("/")
        self.headers = {
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.api+json",
            "Content-Type": "application/json",
        }

    def request(self, method: str, path: str, body: dict | None = None) -> dict:
        request = urllib.request.Request(
            f"{self.url}/api/v1/{path}",
            data=body and json.dumps(body).encode(),
            headers=self.headers,
            method=method,
        )
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)

    def groups(self, start: date) -> Iterator[dict]:
        page, pages = 1, 1
        while page <= pages:
            data = self.request(
                "GET",
                f"transactions?type=all&limit=100&page={page}"
                f"&start={start}&end={today()}",
            )
            pages = data["meta"]["pagination"]["total_pages"]
            yield from data["data"]
            page += 1

    def update(self, group_id: str, journal_id: str, changes: dict) -> None:
        split = {"transaction_journal_id": journal_id, **changes}
        self.request("PUT", f"transactions/{group_id}", {"transactions": [split]})


def run(
    start: date | None = None, *, dry_run: bool = False, verbose: bool = False
) -> str:
    """Classifies transactions since `start`; returns a one-line summary."""
    start = start or today() - timedelta(days=LOOKBACK_DAYS)
    parsers, rules = load_rules(RULES_FILE)
    token = Path(os.environ["FIREFLY_TOKEN_FILE"]).read_text().strip()
    firefly = Firefly(FIREFLY_URL, token)

    updated, unmatched = 0, Counter()
    for group in firefly.groups(start):
        splits = group["attributes"]["transactions"]
        # Updating one split of a split transaction would delete the others
        if len(splits) != 1 or splits[0]["category_name"]:
            continue
        split = splits[0]
        changes = plan(split, parsers, rules)
        if "category_name" not in changes:
            unmatched[changes.get("description", split["description"])] += 1
        if not changes:
            continue
        if verbose or dry_run:
            print(f"{split['date'][:10]} {split['description']!r}: {changes}")
        if not dry_run:
            firefly.update(group["id"], split["transaction_journal_id"], changes)
        updated += 1

    if verbose or dry_run:
        print("\nUncategorized:")
        for description, count in unmatched.most_common():
            print(f"{count:4} {description}")
    verb = "would update" if dry_run else "updated"
    return f"Classification: {verb} {updated}, {sum(unmatched.values())} uncategorized"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--since",
        type=date.fromisoformat,
        help=f"first date to process (default: {LOOKBACK_DAYS} days ago)",
    )
    parser.add_argument(
        "-n", "--dry-run", action="store_true", help="only print the changes"
    )
    args = parser.parse_args()
    print(run(args.since, dry_run=args.dry_run, verbose=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
