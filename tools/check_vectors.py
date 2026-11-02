#!/usr/bin/env python3
"""Fails if the three copies of the crypto test vectors have drifted apart.

1. tools/test_vectors.json must equal a fresh run of tools/gen_test_vectors.py.
2. Every value the firmware self-test (cbc_selftest in firmware/main/cb_crypto.c)
   hard-codes must match tools/test_vectors.json.

The app's test reads the JSON directly, so it can't drift on its own.
Run from anywhere; needs `pip install cryptography`.
"""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
JSON_PATH = ROOT / "tools" / "test_vectors.json"
FIRMWARE = ROOT / "firmware" / "main" / "cb_crypto.c"

# JSON fields that the firmware self-test embeds as hex("...") literals.
HEX_FIELDS = [
    "dev_priv", "app_priv", "dev_pub", "app_pub", "shared", "nd", "na",
    "commitment", "session_key", "pairing_id", "app_fingerprint", "message",
    "reply_request_id", "reply_message",
]


def main() -> int:
    problems = []

    fresh = json.loads(subprocess.run(
        [sys.executable, str(ROOT / "tools" / "gen_test_vectors.py")],
        check=True, capture_output=True, text=True,
    ).stdout)
    stored = json.loads(JSON_PATH.read_text())
    if fresh != stored:
        changed = sorted(k for k in fresh.keys() | stored.keys() if fresh.get(k) != stored.get(k))
        problems.append(f"test_vectors.json is stale ({', '.join(changed)}); "
                        f"regenerate with: python tools/gen_test_vectors.py > tools/test_vectors.json")

    source = FIRMWARE.read_text()
    body = source[source.index("bool cbc_selftest(void)"):]
    # hex("ab" "cd", ...): join adjacent string literals the way the C compiler does.
    literals = {
        "".join(re.findall(r'"([0-9a-f]*)"', m))
        for m in re.findall(r'hex\(\s*((?:"[0-9a-f]*"\s*)+)', body)
    }
    for field in HEX_FIELDS:
        if stored[field] not in literals:
            problems.append(f"cbc_selftest() is missing or has a different `{field}` than the JSON")
    if f"== {int(stored['code'])}" not in body:
        problems.append(f"cbc_selftest() doesn't check pairing code {stored['code']}")
    if f"counter == {stored['counter']}" not in body:
        problems.append(f"cbc_selftest() doesn't check counter {stored['counter']}")

    for p in problems:
        print(f"FAIL: {p}")
    if not problems:
        print(f"OK: reference, JSON and firmware self-test agree ({len(HEX_FIELDS)} values + code + counter)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
