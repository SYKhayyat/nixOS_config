#!/usr/bin/env python3
"""tools/bump-blocklists.py — move the DNS blocklist pins to upstream's latest.

packages/blocklists.nix pins six Hagezi lists, and LibRedirect's list of
front-end instances, by the SHA-256 of their contents. Upstream rebuilds them several times a day, so the pins are stale
the moment they are written, and the machine keeps blocking yesterday's adult
and malware domains until they move. This is the thing that moves them.

    python3 tools/bump-blocklists.py            # pin them all to current
    python3 tools/bump-blocklists.py --check    # what would move, no writes
    python3 tools/bump-blocklists.py --only nsfw

`just switch`, `test` and `build` run this before they rebuild: a pure flake
cannot name a moving target at eval time, so the recipe that rebuilds is the
recipe that moves the pin. The hashes still land in git and show in `git
diff`, and a bad upstream build is undone by reverting one line.

There is no metadata shortcut to read — the digest IS the content — so this
downloads the lists (~16 MB) and hashes them. A
failed download must not abort a rebuild (a dead network is exactly when you
want to rebuild), so it exits non-zero and the justfile turns that into a
warning: the pins stay where they were and the build proceeds.

Exit codes: 0 = pins current (or moved), 1 = --check found drift, 2 = an error
worth reading (unreachable host, unparseable pin file).
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

BASE = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/dnsmasq/"
# Pins that are not a Hagezi list. Must match the url in packages/blocklists.nix.
OTHER_URLS = {
    "libredirect": "https://raw.githubusercontent.com/libredirect/instances/main/data.json",
}
PIN_FILE = Path(__file__).resolve().parent.parent / "packages" / "blocklists.nix"

# "pro" = "sha256-...";  — the only lines this tool edits.
PIN_RE = re.compile(
    r'(?P<lead>^\s*"(?P<key>[A-Za-z0-9.-]+)"\s*=\s*")(?P<hash>sha256-[A-Za-z0-9+/=]+)(?P<tail>";[^\n]*)',
    re.MULTILINE,
)

TIMEOUT = 120


def fetch(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "shaulos-blocklists-bump"})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
        return resp.read()


def sri(data: bytes) -> str:
    """The SRI form Nix's `fetchurl` verifies: sha256-<base64>."""
    return "sha256-" + base64.b64encode(hashlib.sha256(data).digest()).decode()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true", help="report drift, write nothing")
    ap.add_argument("--only", metavar="KEY", help="bump one list, e.g. nsfw")
    args = ap.parse_args()

    text = PIN_FILE.read_text()
    pins = {m.group("key"): m.group("hash") for m in PIN_RE.finditer(text)}
    if not pins:
        print(f"error: no `\"<list>\" = \"sha256-…\"` pins found in {PIN_FILE}", file=sys.stderr)
        return 2
    if args.only and args.only not in pins:
        print(f"error: --only {args.only}: known lists are {', '.join(sorted(pins))}", file=sys.stderr)
        return 2

    keys = [args.only] if args.only else sorted(pins)
    drifted = 0
    replacements = {}

    for key in keys:
        url = OTHER_URLS.get(key, f"{BASE}{key}.txt")
        try:
            data = fetch(url)
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            print(f"error: {key}: cannot fetch {url}: {exc}", file=sys.stderr)
            return 2

        new = sri(data)
        old = pins[key]
        names = sum(1 for line in data.splitlines() if line.startswith(b"local=/"))
        state = "current" if new == old else "MOVED"
        if new != old:
            drifted += 1
            replacements[key] = (old, new)
        print(f"{key:<20} {names:>7} names  {len(data) / 1e6:5.1f} MB  {state}")
        if new != old:
            print(f"{'':<20}   {old}")
            print(f"{'':<20}-> {new}")

    if not drifted:
        print("\nall pins current")
        return 0

    if args.check:
        print(f"\n{drifted} pin(s) would move — run without --check, or `just update-blocklists`")
        return 1

    for key, (old, new) in replacements.items():
        text = text.replace(f'"{key}" = "{old}"', f'"{key}" = "{new}"', 1)
    PIN_FILE.write_text(text)
    print(f"\n{drifted} pin(s) written to {PIN_FILE}")
    print("`just switch` rebuilds and reloads dnsmasq; nothing else is needed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
