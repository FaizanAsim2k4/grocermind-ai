#!/usr/bin/env python3
"""Latency report from the server's request log lines.

Usage:
    python scripts/p95.py railway.log
    railway logs | python scripts/p95.py          (Railway CLI)
    python scripts/p95.py --min-count 5 a.log b.log

Reads any text (plain or `railway logs --json`); lines that do not hold a request record are ignored, so a timestamp or other
prefix added by the host does not matter. Prints, per endpoint: count, average, p50, p95, p99
and the number of 5xx answers. Numbers in the path (ids) are shown as {id}.
Percentiles use the nearest-rank method.
"""
import argparse
import json
import math
import re
import sys
from collections import defaultdict

RECORD = re.compile(r'\{\s*"kind"\s*:\s*"req"')
DECODER = json.JSONDecoder()
NUMBER = re.compile(r"/\d+(?=/|$)")


def percentile(sorted_values, p):
    """Nearest-rank percentile of an already sorted list."""
    if not sorted_values:
        return 0.0
    rank = max(1, math.ceil(p / 100 * len(sorted_values)))
    return sorted_values[rank - 1]


def parse(lines):
    """Yields (endpoint, status, ms) for every request record found in the lines."""
    for line in lines:
        # `railway logs --json` wraps the app line in a string, which escapes the quotes.
        match = RECORD.search(line) or RECORD.search(line := line.replace('\\"', '"'))
        if not match:
            continue
        try:
            rec, _end = DECODER.raw_decode(line, match.start())
            ms = float(rec["ms"])
            endpoint = f"{rec['method']} {NUMBER.sub('/{id}', str(rec['path']))}"
            yield endpoint, int(rec.get("status", 0)), ms
        except (ValueError, KeyError, TypeError):
            continue


def summarize(records):
    """{endpoint: dict(count, avg, p50, p95, p99, errors)}."""
    times, errors = defaultdict(list), defaultdict(int)
    for endpoint, status, ms in records:
        times[endpoint].append(ms)
        if status >= 500:
            errors[endpoint] += 1
    out = {}
    for endpoint, values in times.items():
        values.sort()
        out[endpoint] = {
            "count": len(values),
            "avg": sum(values) / len(values),
            "p50": percentile(values, 50),
            "p95": percentile(values, 95),
            "p99": percentile(values, 99),
            "errors": errors[endpoint],
        }
    return out


def render(summary, min_count=1):
    rows = sorted(((e, s) for e, s in summary.items() if s["count"] >= min_count), key=lambda r: -r[1]["p95"])
    if not rows:
        return "No request records found."
    width = max(len("endpoint"), *(len(e) for e, _ in rows))
    head = f"{'endpoint':<{width}}  {'count':>6}  {'avg ms':>8}  {'p50':>8}  {'p95':>8}  {'p99':>8}  {'5xx':>4}"
    lines = [head, "-" * len(head)]
    for endpoint, s in rows:
        lines.append(
            f"{endpoint:<{width}}  {s['count']:>6}  {s['avg']:>8.1f}  {s['p50']:>8.1f}  {s['p95']:>8.1f}  {s['p99']:>8.1f}  {s['errors']:>4}"
        )
    total = sum(s["count"] for _, s in rows)
    lines.append(f"{total} requests, sorted by p95 (slowest first)")
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("files", nargs="*", help="log files (default: standard input)")
    parser.add_argument("--min-count", type=int, default=1, help="hide endpoints with fewer requests")
    args = parser.parse_args(argv)

    def lines():
        if not args.files:
            yield from sys.stdin
        for name in args.files:
            with open(name, encoding="utf-8", errors="replace") as f:
                yield from f

    print(render(summarize(parse(lines())), args.min_count))


if __name__ == "__main__":
    main()
