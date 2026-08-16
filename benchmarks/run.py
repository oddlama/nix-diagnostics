#!/usr/bin/env python3
"""Run isolated nix-diagnostics evaluator benchmarks using only Python's stdlib."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import platform
import shutil
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Iterable

ROOT = Path(__file__).resolve().parent
EXPRESSION = ROOT / "evaluate.nix"
DEFAULT_MATRIX = {
    "wide": [10, 100, 500],
    "deep": [10, 50, 200],
    "shared": [10, 50, 200],
    "source-heavy": [10, 50, 100],
}
DEFAULT_PHASES = [
    "construct",
    "admit",
    "validate",
    "compact",
    "graphical",
    "throw-render",
    "guard",
]


def parse_csv(value: str) -> list[str]:
    return [item.strip() for item in value.split(",") if item.strip()]


def nearest_percentile(values: list[float], percentile: float) -> float:
    ordered = sorted(values)
    index = round((len(ordered) - 1) * percentile)
    return ordered[index]


def command_for(
    nix: str,
    workload: str,
    phase: str,
    scale: int,
    source_bytes: int,
) -> list[str]:
    application = (
        "f: f { "
        f"workload = {json.dumps(workload)}; "
        f"phase = {json.dumps(phase)}; "
        f"scale = {scale}; "
        f"sourceBytes = {source_bytes}; "
        "}"
    )
    return [
        nix,
        "eval",
        "--no-eval-cache",
        "--raw",
        "--file",
        str(EXPRESSION),
        "--apply",
        application,
    ]


def measure(command: list[str], time_bin: str, expected_status: int) -> dict[str, object]:
    with tempfile.NamedTemporaryFile(mode="r+", encoding="utf-8") as timing:
        completed = subprocess.run(
            [time_bin, "-f", "%e %M", "-o", timing.name, "--", *command],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        timing.seek(0)
        timing_lines = timing.read().strip().splitlines()
        fields = timing_lines[-1].split() if timing_lines else []
    if len(fields) != 2:
        raise RuntimeError("GNU time did not produce wall-time and RSS measurements")
    if completed.returncode != expected_status:
        raise RuntimeError(
            f"benchmark exited {completed.returncode}, expected {expected_status}: "
            + " ".join(command)
        )
    return {
        "wall_seconds": float(fields[0]),
        "peak_rss_kib": int(fields[1]),
        "exit_status": completed.returncode,
    }


def selected_cases(workloads: list[str], scales: list[int] | None) -> Iterable[tuple[str, int]]:
    for workload in workloads:
        defaults = DEFAULT_MATRIX[workload]
        for scale in scales if scales is not None else defaults:
            yield workload, scale


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nix", default=os.environ.get("NIX", "nix"), help="Nix or Lix executable")
    parser.add_argument(
        "--time-bin",
        default=os.environ.get("TIME_BIN", "time"),
        help="GNU time executable",
    )
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--samples", type=int, default=5)
    parser.add_argument("--source-bytes", type=int, default=4096)
    parser.add_argument("--workloads", type=parse_csv, default=list(DEFAULT_MATRIX))
    parser.add_argument("--phases", type=parse_csv, default=DEFAULT_PHASES)
    parser.add_argument(
        "--scales",
        type=lambda value: [int(item) for item in parse_csv(value)],
        help="Override the default scales for every selected workload",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("benchmark-results.json"),
        help="JSON result path",
    )
    args = parser.parse_args()

    if args.warmups < 0 or args.samples < 1:
        parser.error("warmups must be non-negative and samples must be positive")
    unknown_workloads = sorted(set(args.workloads) - set(DEFAULT_MATRIX))
    unknown_phases = sorted(set(args.phases) - set(DEFAULT_PHASES))
    if unknown_workloads:
        parser.error(f"unknown workloads: {', '.join(unknown_workloads)}")
    if unknown_phases:
        parser.error(f"unknown phases: {', '.join(unknown_phases)}")
    if args.scales is not None and any(scale < 1 for scale in args.scales):
        parser.error("scales must be positive")
    if args.source_bytes < 1:
        parser.error("source-bytes must be positive")

    nix = shutil.which(args.nix)
    if nix is None:
        parser.error(f"evaluator executable not found: {args.nix}")
    time_bin = shutil.which(args.time_bin)
    if time_bin is None:
        parser.error(f"GNU time executable not found: {args.time_bin}")

    version = subprocess.run(
        [nix, "--version"],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=True,
    ).stdout.strip()
    results: list[dict[str, object]] = []

    print("workload       scale phase       median(s) p95(s)  median-rss(KiB)")
    print("-------------- ----- ----------- --------- ------- ---------------")
    for workload, scale in selected_cases(args.workloads, args.scales):
        for phase in args.phases:
            command = command_for(nix, workload, phase, scale, args.source_bytes)
            expected_status = 1 if phase == "guard" else 0
            for _ in range(args.warmups):
                measure(command, time_bin, expected_status)
            samples = [measure(command, time_bin, expected_status) for _ in range(args.samples)]
            walls = [float(sample["wall_seconds"]) for sample in samples]
            rss = [int(sample["peak_rss_kib"]) for sample in samples]
            summary = {
                "wall_min_seconds": min(walls),
                "wall_median_seconds": statistics.median(walls),
                "wall_p95_seconds": nearest_percentile(walls, 0.95),
                "wall_max_seconds": max(walls),
                "peak_rss_median_kib": statistics.median(rss),
                "peak_rss_max_kib": max(rss),
            }
            results.append(
                {
                    "workload": workload,
                    "scale": scale,
                    "phase": phase,
                    "source_bytes": args.source_bytes if workload == "source-heavy" else None,
                    "expected_exit_status": expected_status,
                    "command": command,
                    "samples": samples,
                    "summary": summary,
                }
            )
            print(
                f"{workload:14} {scale:5d} {phase:11} "
                f"{summary['wall_median_seconds']:9.3f} "
                f"{summary['wall_p95_seconds']:7.3f} "
                f"{summary['peak_rss_median_kib']:15.0f}"
            )

    document = {
        "format": "nix-diagnostics-benchmark",
        "version": 1,
        "recorded_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "evaluator": version,
        "machine": {
            "platform": platform.platform(),
            "machine": platform.machine(),
            "processor": platform.processor(),
            "logical_cpus": os.cpu_count(),
        },
        "configuration": {
            "warmups": args.warmups,
            "samples": args.samples,
            "eval_cache": False,
            "isolated_processes": True,
            "source_bytes": args.source_bytes,
        },
        "results": results,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(document, indent=2) + "\n", encoding="utf-8")
    print(f"\nwrote {args.output}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        print("interrupted", file=sys.stderr)
        raise SystemExit(130)
