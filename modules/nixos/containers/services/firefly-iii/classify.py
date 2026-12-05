"""Parses and classifies imported transactions with the rules in CLASSIFY_RULES:
rewrites raw bank descriptions, fills in missing counterparties, sets categories
and tags. Only uncategorized transactions get categories, so manual ones stick."""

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
# Notes lines: the raw description once rewritten, which also marks it as parsed, and
# the rule behind the category, which keeps it up to date until changed by hand
ORIGINAL_PREFIX = "Original description: "
RULE_PREFIX = "Category rule: "
COUNTERPARTY_SIDE = {"withdrawal": "destination", "deposit": "source"}
# Skips opening balances and reconciliations
TYPES = {"withdrawal", "deposit", "transfer"}


def today() -> date:
    # In the local timezone, like Firefly III's dates
    return datetime.now(UTC).astimezone().date()


@dataclass
class Parser:
    pattern: re.Pattern[str]
    # Format string over the named groups; defaults to `desc`, then `payee`
    description: str | None


@dataclass
class Rule:
    pattern: re.Pattern[str]
    category: str | None
    tags: list[str]
    type: str | None


def load_rules(path: Path) -> tuple[list[Parser], list[Rule]]:
    data = tomllib.loads(path.read_text())
    parsers = [
        Parser(re.compile(p["pattern"], re.IGNORECASE), p.get("description"))
        for p in data.get("parser", [])
    ]
    for parser in parsers:
        if (
            not parser.description
            and not {"desc", "payee"} & parser.pattern.groupindex.keys()
        ):
            msg = f"parser needs a `desc` or `payee` group: {parser.pattern.pattern}"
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


def get_note(notes: str, prefix: str) -> str | None:
    for line in notes.splitlines():
        if line.startswith(prefix):
            return line.removeprefix(prefix)
    return None


def set_note(notes: str, prefix: str, value: str) -> str:
    lines = [line for line in notes.splitlines() if not line.startswith(prefix)]
    # Our lines go together, after a blank line
    ours = any(line.startswith((ORIGINAL_PREFIX, RULE_PREFIX)) for line in lines)
    return ("\n".join(lines).rstrip() + ("\n" if ours else "\n\n")).lstrip() + (
        f"{prefix}{value}"
    )


def plan(
    split: dict, parsers: list[Parser], rules: list[Rule], *, force: bool = False
) -> tuple[dict[str, object], Rule | None]:
    """Changes to apply to a split, and the rule that set its category. Categories set
    by hand are kept, unless `force`."""
    changes: dict[str, object] = {}
    description = split["description"]
    notes = split.get("notes") or ""
    side = COUNTERPARTY_SIDE.get(split["type"])
    counterparty = (side and split.get(f"{side}_name")) or ""

    if (raw := get_note(notes, ORIGINAL_PREFIX)) is None:
        raw = description
        for parser in parsers:
            if match := parser.pattern.search(description):
                groups = {
                    k: " ".join(v.split()) for k, v in match.groupdict("").items()
                }
                payee = groups.get("payee")
                new = (
                    parser.description.format_map(groups)
                    if parser.description
                    else groups.get("desc") or payee
                )
                if new and new != description:
                    description = changes["description"] = new
                    notes = changes["notes"] = set_note(notes, ORIGINAL_PREFIX, raw)
                if payee and side and is_placeholder(counterparty):
                    counterparty = changes[f"{side}_name"] = payee
                break

    text = f"{description}\n{counterparty}\n{raw}"
    tags = list(split["tags"])
    category_rule = None
    for rule in rules:
        if rule.type in (None, split["type"]) and rule.pattern.search(text):
            tags += [t for t in rule.tags if t not in tags]
            if rule.category and not category_rule:
                category_rule = rule
    if tags != split["tags"]:
        changes["tags"] = tags

    category = split["category_name"]
    previous = get_note(notes, RULE_PREFIX)
    ours = not category or (previous or "").startswith(f"{category} (")
    if category_rule and (ours or force):
        if category_rule.category != category:
            changes["category_name"] = category_rule.category
        # Category and pattern: a rule edit updates the line, not the category
        line = f"{category_rule.category} ({category_rule.pattern.pattern})"
        if line != previous:
            changes["notes"] = set_note(notes, RULE_PREFIX, line)
    return changes, category_rule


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
    start: date | None = None,
    *,
    dry_run: bool = False,
    force: bool = False,
    verbose: bool = False,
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
        if len(splits) != 1 or splits[0]["type"] not in TYPES:
            continue
        split = splits[0]
        changes, rule = plan(split, parsers, rules, force=force)
        if not rule and not split["category_name"]:
            unmatched[changes.get("description", split["description"])] += 1
        if not changes:
            continue
        if verbose or dry_run:
            print(f"{split['date'][:10]} {split['description']!r}: {changes}")
            if rule and "category_name" in changes:
                old = split["category_name"] or "none"
                print(
                    f"    {old} -> {rule.category}, matching {rule.pattern.pattern!r}"
                )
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
    parser.add_argument(
        "--recategorize",
        action="store_true",
        help="also override categories set by hand, or before rules were recorded",
    )
    args = parser.parse_args()
    print(run(args.since, dry_run=args.dry_run, force=args.recategorize, verbose=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
