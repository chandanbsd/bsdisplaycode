#!/usr/bin/env python3
"""Migration 0.2.0 to 0.3.0: add `flow: auto` to baseline/baseline.yml when the key is missing.

Usage: migrate.py <repo> --dry-run | --confirm
--dry-run prints what would change and changes nothing; --confirm applies it. A `flow` that is already set is never
touched, so the engineer can choose `explicit` before this runs. Line endings are kept. Exits 1 when
baseline/baseline.yml is missing or is not UTF-8 text, and 2 on a bad command line.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import List, Optional

FLOW_RE = re.compile(r"^flow[ \t]*:", re.M)


def main(argv: Optional[List[str]] = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if len(args) != 2 or args[1] not in ("--dry-run", "--confirm"):
        print("usage: migrate.py <repo> --dry-run | --confirm", file=sys.stderr)
        return 2
    path = Path(args[0]) / "baseline" / "baseline.yml"
    if not path.is_file():
        print("error: %s does not exist" % path, file=sys.stderr)
        return 1
    try:
        with open(path, encoding="utf-8", newline="") as f:
            text = f.read()
    except UnicodeDecodeError:
        print("error: %s is not UTF-8 text; fix it by hand and run again" % path, file=sys.stderr)
        return 1
    if FLOW_RE.search(text):
        print("keep flow in baseline/baseline.yml: it is already set")
        return 0
    if args[1] == "--dry-run":
        print("add flow: auto to baseline/baseline.yml")
        return 0
    newline = "\r\n" if "\r\n" in text else "\n"
    if text and not text.endswith("\n"):
        text += newline
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text + "flow: auto" + newline)
    print("added flow: auto to baseline/baseline.yml")
    return 0


if __name__ == "__main__":
    sys.exit(main())
