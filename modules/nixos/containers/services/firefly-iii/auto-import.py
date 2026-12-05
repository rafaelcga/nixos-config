"""Imports every Data Importer JSON config in IMPORT_DIR and publishes to ntfy when an
import fails or an Enable Banking authorization is about to expire."""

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

IMPORT_DIR = Path(os.environ["IMPORT_DIR"])
ARTISAN = os.environ["ARTISAN"]
EB_API = "https://api.enablebanking.com"
# Days before expiry that trigger a reminder (runs are daily)
REMIND_DAYS = {14, 7, 3, 1}
# 73/76: nothing new to import
OK_EXIT_CODES = {0, 73, 76}
GENERAL_ERROR = 1
# Transaction already imported: expected, as each run overlaps the previous ones
DUPLICATE_ERROR = "a115"


def read(env: str) -> str:
    return Path(os.environ[env]).read_text().strip()


def eb_token() -> str:
    # Same claims the Data Importer signs its own requests with
    now = int(time.time())
    claims = {
        "iss": "enablebanking.com",
        "aud": "api.enablebanking.com",
        "iat": now,
        "exp": now + 3600,
    }
    return jwt.encode(
        claims,
        read("EB_PRIVATE_KEY_FILE"),
        algorithm="RS256",
        headers={"kid": read("EB_APP_ID_FILE")},
    )


def check_sessions(config: Path, token: str) -> list[str]:
    problems = []
    sessions = json.loads(config.read_text()).get("enable_banking_sessions", [])
    for session in sessions:
        request = urllib.request.Request(
            f"{EB_API}/sessions/{session}",
            headers={"Authorization": f"Bearer {token}"},
        )
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                data = json.load(response)
        except (OSError, ValueError) as error:
            problems.append(
                f"{config.name}: could not check session {session}: {error}"
            )
            continue

        status = data.get("status")
        if status != "AUTHORIZED":
            problems.append(f"{config.name}: bank authorization is {status}")
            continue

        valid_until = data.get("access", {}).get("valid_until")
        if not valid_until:
            continue
        expiry = datetime.fromisoformat(valid_until)
        if expiry.tzinfo is None:
            expiry = expiry.replace(tzinfo=UTC)
        days = (expiry - datetime.now(UTC)).days
        if days <= 0 or days in REMIND_DAYS:
            problems.append(
                f"{config.name}: bank authorization expires in {max(days, 0)} day(s)"
                f" ({expiry:%Y-%m-%d})"
            )
    return problems


def run_import(config: Path) -> str | None:
    result = subprocess.run(
        [ARTISAN, "importer:import", str(config)],
        check=False,
        capture_output=True,
        text=True,
    )
    output = (result.stdout + result.stderr).strip()
    print(f"== {config.name} (exit {result.returncode})\n{output}", flush=True)
    if result.returncode in OK_EXIT_CODES or (
        result.returncode == GENERAL_ERROR and only_duplicates(output)
    ):
        return None
    tail = "\n".join(output.splitlines()[-15:])
    return f"{config.name}: import failed (exit {result.returncode})\n{tail}"


def only_duplicates(output: str) -> bool:
    # Duplicates are reported as errors: fine as long as every error is one
    total = sum(int(n) for n in re.findall(r"There are (\d+) error\(s\)", output))
    codes = re.findall(r"^Import index \d+: \[(\w+)\]", output, re.MULTILINE)
    return total > 0 and len(codes) == total and set(codes) == {DUPLICATE_ERROR}


def publish(title: str, message: str, priority: str) -> bool:
    # On failure the message goes to the journal, and the host notifies of the failed run
    try:
        _publish(title, message, priority)
    except OSError as error:
        print(
            f"Could not publish to ntfy: {error}\n{title}\n{message}", file=sys.stderr
        )
        return False
    return True


def _publish(title: str, message: str, priority: str) -> None:
    request = urllib.request.Request(
        os.environ["NTFY_URL"],
        data=message.encode(),
        headers={
            "Authorization": f"Bearer {read('NTFY_TOKEN_FILE')}",
            "Title": title,
            "Priority": priority,
            "Tags": "moneybag",
        },
    )
    with urllib.request.urlopen(request, timeout=30):
        pass


def main() -> int:
    configs = sorted(IMPORT_DIR.glob("*.json"))
    if not configs:
        # The timer is pointless without one: likely a misplaced or misnamed config
        print(f"No JSON configs in {IMPORT_DIR}", file=sys.stderr)
        return 1

    reminders = []
    try:
        token = eb_token()
        for config in configs:
            reminders += check_sessions(config, token)
    # Anything (bad key, unreadable config...) must not prevent the imports
    except Exception as error:  # noqa: BLE001
        reminders.append(f"Could not check the Enable Banking authorizations: {error}")

    failures = [failure for config in configs if (failure := run_import(config))]

    published = True
    if reminders:
        published &= publish(
            "Firefly III: authenticate again",
            "\n".join(reminders)
            + "\n\nRun an Enable Banking import in the Data Importer and copy its"
            " configuration JSON to the auto-import directory.",
            "high",
        )
    if failures:
        published &= publish(
            "Firefly III: import failed", "\n\n".join(failures), "high"
        )

    return 0 if published and not failures else 1


if __name__ == "__main__":
    sys.exit(main())
