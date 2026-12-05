"""Imports every Data Importer JSON config in IMPORT_DIR, then classifies the
transactions (see classify.py). Exits non-zero when an import or the classification
fails, or an Enable Banking authorization needs renewing: the host then notifies."""

import json
import os
import re
import subprocess
import sys
import time
import urllib.request
from datetime import UTC, datetime
from pathlib import Path

import jwt  # ty: ignore[import-not-found]  # provided by the Nix python env

import classify

IMPORT_DIR = Path(os.environ["IMPORT_DIR"])
ARTISAN = os.environ["ARTISAN"]
# Days before expiry that trigger a reminder (runs are daily)
REMIND_DAYS = {14, 7, 3, 1}
# 73/76: nothing new to import
OK_EXIT_CODES = {0, 73, 76}
GENERAL_ERROR = 1
# Transaction already imported: expected, as each run overlaps the previous ones
DUPLICATE_ERROR = "a115"
RENEW_HINT = (
    "To renew:\n"
    "1. Data Importer: new Enable Banking import (no config upload), log in to the"
    " bank, map to the existing account, download the config.\n"
    "2. Copy it to the server and run: firefly-iii-install-config <file>"
)


def eb_token() -> str:
    # Same claims the Data Importer signs its own requests with
    now = int(time.time())
    return jwt.encode(
        {
            "iss": "enablebanking.com",
            "aud": "api.enablebanking.com",
            "iat": now,
            "exp": now + 3600,
        },
        Path(os.environ["EB_PRIVATE_KEY_FILE"]).read_text(),
        algorithm="RS256",
        headers={"kid": Path(os.environ["EB_APP_ID_FILE"]).read_text().strip()},
    )


def session_problem(session: str, token: str) -> str | None:
    request = urllib.request.Request(
        f"https://api.enablebanking.com/sessions/{session}",
        headers={"Authorization": f"Bearer {token}"},
    )
    with urllib.request.urlopen(request, timeout=30) as response:
        data = json.load(response)

    if data.get("status") != "AUTHORIZED":
        return f"bank authorization is {data.get('status')}"
    valid_until = data.get("access", {}).get("valid_until")
    if not valid_until:
        return None
    expiry = datetime.fromisoformat(valid_until)
    days = (expiry.replace(tzinfo=expiry.tzinfo or UTC) - datetime.now(UTC)).days
    if days <= 0 or days in REMIND_DAYS:
        return (
            f"bank authorization expires in {max(days, 0)} day(s) ({expiry:%Y-%m-%d})"
        )
    return None


def only_duplicates(output: str) -> bool:
    # Duplicates are reported as errors: fine as long as every error is one
    total = sum(int(n) for n in re.findall(r"There are (\d+) error\(s\)", output))
    codes = re.findall(r"^Import index \d+: \[(\w+)\]", output, re.MULTILINE)
    return total > 0 and len(codes) == total and set(codes) == {DUPLICATE_ERROR}


def run_import(config: Path) -> bool:
    result = subprocess.run(
        [ARTISAN, "importer:import", str(config)],
        check=False,
        capture_output=True,
        text=True,
    )
    output = (result.stdout + result.stderr).strip()
    print(f"== {config.name} (exit {result.returncode})\n{output}", flush=True)
    return result.returncode in OK_EXIT_CODES or (
        result.returncode == GENERAL_ERROR and only_duplicates(output)
    )


def main() -> int:
    configs = sorted(IMPORT_DIR.glob("*.json"))
    if not configs:
        # The timer is pointless without one: likely a misplaced or misnamed config
        print(f"No JSON configs in {IMPORT_DIR}", file=sys.stderr)
        return 1

    # Imports first, so the problems below end up last in the notification
    failed = [config.name for config in configs if not run_import(config)]

    problems = [f"{name}: import failed" for name in failed]
    # Also retries recent uncategorized transactions, e.g. after adding rules
    try:
        print(classify.run(), flush=True)
    except Exception as error:  # noqa: BLE001
        problems.append(f"Could not classify the transactions: {error}")
    renew = []
    try:
        token = eb_token()
        for config in configs:
            sessions = json.loads(config.read_text()).get("enable_banking_sessions", [])
            for session in sessions:
                if problem := session_problem(session, token):
                    renew.append(f"{config.name}: {problem}")
    # Network, key or config errors: reported like any other problem
    except Exception as error:  # noqa: BLE001
        problems.append(f"Could not check the Enable Banking authorizations: {error}")

    if renew:
        problems += [*renew, RENEW_HINT]
    for problem in problems:
        print(problem, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
