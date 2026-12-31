#!/usr/bin/env python3
"""Validate diagnostic/inputs.json for the run-native diagnostic workflow (F3).

Accepted, and nothing else:
- part A: part_a_run_id, stock_run_id and stock_zip_sha256 all null;
- part B: two positive integer run ids and a 64-hex lowercase sha256.
Prints mode=A|B and the three values as KEY=value lines (for $GITHUB_OUTPUT); exits 1 with
the reason on anything else (a partial tuple, a bad id or digest, unknown keys).
"""
import json
import re
import sys

KEYS = ("part_a_run_id", "stock_run_id", "stock_zip_sha256")


def check(doc):
    if not isinstance(doc, dict):
        raise ValueError("inputs.json is not an object")
    extra = set(doc) - set(KEYS) - {"comment"}
    if extra:
        raise ValueError(f"unknown keys: {sorted(extra)}")
    missing = [k for k in KEYS if k not in doc]
    if missing:
        raise ValueError(f"missing keys: {missing}")
    vals = [doc[k] for k in KEYS]
    if all(v is None for v in vals):
        return {"mode": "A", "part_a_run_id": "", "stock_run_id": "", "stock_zip_sha256": ""}
    if any(v is None for v in vals):
        raise ValueError("partial tuple: set all three for part B, or none for part A")
    a, s, d = vals
    for name, v in (("part_a_run_id", a), ("stock_run_id", s)):
        if isinstance(v, bool) or not isinstance(v, int) or v <= 0:
            raise ValueError(f"{name} must be a positive integer run id, got {v!r}")
    if a == s:
        raise ValueError("part_a_run_id and stock_run_id are the same run")
    if not isinstance(d, str) or not re.fullmatch(r"[0-9a-f]{64}", d):
        raise ValueError(f"stock_zip_sha256 must be 64 lowercase hex digits, got {d!r}")
    return {"mode": "B", "part_a_run_id": str(a), "stock_run_id": str(s), "stock_zip_sha256": d}


def main(argv):
    path = argv[1] if len(argv) > 1 else "toolchains/carry/windows/diagnostic/inputs.json"
    try:
        with open(path, encoding="utf-8") as f:
            result = check(json.load(f))
    except (ValueError, json.JSONDecodeError) as exc:
        print(f"inputs.json rejected: {exc}", file=sys.stderr)
        return 1
    for k, v in result.items():
        print(f"{k}={v}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
