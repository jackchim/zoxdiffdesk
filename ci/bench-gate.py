#!/usr/bin/env python3
"""Compares tonight's benchmark reports with the last seven days (M2-07, design plan §8).

    ci/bench-gate.py CURRENT_DIR [HISTORY_DIR] [--days 7] [--warn 1.10] [--fail 2.0] [--same-host]

CURRENT_DIR holds the JSON reports of `zdd-bench repo`; HISTORY_DIR holds earlier ones in any
layout. For every repository and metric, the ratio is tonight's median over the median of the
earlier medians from the last `--days` days. Above `--warn` the metric is flagged; above
`--fail` the script exits 1.

On GitHub's shared Macs timings swing by 50% from one run to the next, so the nightly job
there flags at 10% and fails only at 2x (the same rule the other CI timing checks follow).
On the benchmark Mac, once there is one, run with `--fail 1.10 --same-host`: the design
plan's "退化超过 10% 时构建失败". Metrics marked unstable (CV above 5% twice) are never failed.

A metric that carries a `workload` fingerprint (the commits it read) is compared only with
earlier runs of the same workload. When the commits change, for example because the commit
list's order changed, tonight's run starts a new baseline instead of reading as a regression.
"""
import argparse
import datetime as dt
import glob
import json
import os
import statistics
import sys


def load(directory):
    reports = []
    for path in glob.glob(os.path.join(directory, "**", "*.json"), recursive=True):
        try:
            with open(path) as f:
                r = json.load(f)
            if "metrics" in r and "name" in r:
                reports.append(r)
        except (OSError, ValueError):
            continue
    return reports


def when(report):
    return dt.datetime.fromisoformat(report["date"].replace("Z", "+00:00"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("current")
    ap.add_argument("history", nargs="?")
    ap.add_argument("--days", type=int, default=7)
    ap.add_argument("--warn", type=float, default=1.10)
    ap.add_argument("--fail", type=float, default=2.0)
    ap.add_argument("--same-host", action="store_true")
    a = ap.parse_args()

    current = load(a.current)
    if not current:
        sys.exit("no benchmark reports in " + a.current)
    history = load(a.history) if a.history and os.path.isdir(a.history) else []

    rows, failed, flagged = [], 0, 0
    for r in sorted(current, key=lambda r: r["name"]):
        since = when(r) - dt.timedelta(days=a.days)
        earlier = [h for h in history
                   if h["name"] == r["name"] and since <= when(h) < when(r)
                   and (not a.same_host or h.get("host") == r.get("host"))]
        for m in r["metrics"]:
            same_metric = [x for h in earlier for x in h["metrics"]
                           if x["metric"] == m["metric"] and x["runs"] > 0]
            past = [x["median_ms"] for x in same_metric if x.get("workload") == m.get("workload")]
            base = statistics.median(past) if past else None
            ratio = m["median_ms"] / base if base else None
            state = "new workload, no history" if same_metric and not past else "no history"
            if ratio is not None:
                state = "ok"
                if ratio > a.warn:
                    state, flagged = "slower", flagged + 1
                if ratio > a.fail and not m["unstable"]:
                    state, failed = "FAILED", failed + 1
            if m["unstable"]:
                state += ", unstable (CV > 5%)"
            rows.append((r["name"], m["metric"], m["median_ms"], m["p95_ms"], m["cv"],
                         base, ratio, len(past), state))

    host = current[0].get("host", "?")
    lines = [f"### Benchmarks ({host}; git {current[0].get('git', '?')})", "",
             ("Benchmark Mac. " if a.same_host else "Indicative only on shared CI Macs. ") + f"Flag above {a.warn:.2f}x the {a.days}-day median, fail above {a.fail:.2f}x.", "",
             "| repository | metric | median ms | p95 ms | CV | 7-day median | ratio | earlier runs | state |",
             "|---|---|---:|---:|---:|---:|---:|---:|---|"]
    for name, metric, med, p95, cv, base, ratio, n, state in rows:
        lines.append(f"| {name} | {metric} | {med:.1f} | {p95:.1f} | {cv:.1%} | "
                     f"{'' if base is None else f'{base:.1f}'} | {'' if ratio is None else f'{ratio:.2f}'} | {n} | {state} |")
        if state.startswith("FAILED"):
            print(f"::error::{name} {metric}: median {med:.1f} ms is {ratio:.2f}x the {a.days}-day median {base:.1f} ms")
        elif state.startswith("slower"):
            print(f"::warning::{name} {metric}: median {med:.1f} ms is {ratio:.2f}x the {a.days}-day median {base:.1f} ms")
    table = "\n".join(lines)
    print(table)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write(table + "\n")
    print(f"{flagged} slower, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
