#!/usr/bin/env python3
"""Runs the benchmarks of both languages and prints one table, in GB/s.

    scripts/bench.py                       cargo, and java from the PATH
    scripts/bench.py --java JDK [JDK ...]  one column per JDK
    scripts/bench.py --quick               a check that everything runs, no result
    scripts/bench.py --save results.json   also keeps the numbers

Rust shows the median of criterion, Java the mean of JMH over three JVMs. A row
marked with ~ has a column whose uncertainty exceeds 5 %.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINES = {"scan": ("regex", "set-8-15"), "csv": ("fastCsv", "10-5-16")}


def rust(quick):
    out = ROOT / "rust/target/criterion"
    for group in ("scan", "csv"):
        shutil.rmtree(out / group, ignore_errors=True)
    limits = ["--quick"] if quick else ["--warm-up-time", "1", "--measurement-time", "3"]
    subprocess.run(["cargo", "bench", "-q", "-p", "findchars-bench", "--bench", "scan", "--bench", "csv",
                    "--", "--noplot", *limits], cwd=ROOT / "rust", check=True, stdout=subprocess.DEVNULL)
    results = {}
    for file in [f for g in ("scan", "csv") for f in out.glob(f"{g}/*/*/new/estimates.json")]:
        group, function, config = file.parts[-5:-2]
        size = json.loads((file.parent / "benchmark.json").read_text())["throughput"]["Bytes"]
        median = json.loads(file.read_text())["median"]
        time, interval = median["point_estimate"], median["confidence_interval"]
        spread = (interval["upper_bound"] - interval["lower_bound"]) / 2 / time
        results[f"{group} {function} {config}"] = (size / time, spread, size)
    return results


def java(home, quick, sizes):
    jar = next((ROOT / "java/libfindchars-bench/target").glob("libfindchars-bench-*.jar"))
    limits = ["-f", "1", "-wi", "1", "-i", "1", "-w", "200ms", "-r", "200ms"] if quick else []
    results = {}
    for name in ("Scan", "Csv"):
        group = name.lower()
        baseline, config = BASELINES[group]
        for only in ([f"{name}Benchmark.findchars"], [f"{name}Benchmark.{baseline}", "-p", f"config={config}"]):
            with tempfile.NamedTemporaryFile(suffix=".json") as file:
                subprocess.run([f"{home}/bin/java" if home else "java", "-jar", jar, *only, *limits,
                                "-rf", "json", "-rff", file.name], check=True, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL)
                for run in json.loads(Path(file.name).read_text()):
                    config_ = run["params"]["config"]
                    size = sizes[f"{group} findchars {config_}"][2]
                    metric = run["primaryMetric"]
                    error = metric["scoreError"]
                    error = float("nan") if isinstance(error, str) else error
                    key = f"{group} {run['benchmark'].split('.')[-1]} {config_}"
                    results[key] = (size / metric["score"], error / metric["score"], size)
    return results


def version(home):
    text = subprocess.run([f"{home}/bin/java" if home else "java", "-version"], capture_output=True, text=True).stderr
    return re.search(r'"(\d+)', text)[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--java", nargs="+", default=[""], metavar="JDK")
    parser.add_argument("--quick", action="store_true")
    parser.add_argument("--save", type=Path)
    args = parser.parse_args()
    env = {**os.environ, **({"JAVA_HOME": args.java[0]} if args.java[0] else {})}
    subprocess.run(["./mvnw", "-q", "package", "-DskipTests", "-pl", "libfindchars-bench", "-am"],
                   cwd=ROOT / "java", env=env, check=True)
    columns = {"Rust": rust(args.quick)}
    for home in args.java:
        columns[f"Java {version(home)}"] = java(home, args.quick, columns["Rust"])
    if args.save:
        args.save.write_text(json.dumps(columns, indent=1) + "\n")
    print("| |", " | ".join(columns), "|\n|---|" + "---:|" * len(columns))
    for key in dict.fromkeys(k for results in reversed(columns.values()) for k in results):
        cells = [results.get(key) for results in columns.values()]
        noisy = any(cell and cell[1] > 0.05 for cell in cells)
        print(f"| {'~ ' if noisy else ''}{key} |", " | ".join(f"{c[0]:.2f}" if c else "" for c in cells), "|")


main()
