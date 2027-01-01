#!/usr/bin/env python3
"""Fails when code that lean/ models has changed since its proof was reviewed.

lean/sources.lock holds a hash of every modelled file, ignoring comments,
blank lines and Rust test modules. After a change: compare the code with its
model, adapt the proof if needed, then run with --update.
"""
import hashlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCK = ROOT / "lean/sources.lock"
RUST = "rust/findchars/src/"
JAVA = "java/libfindchars/src/main/java/org/knownhosts/libfindchars/"

# Lean module -> the files it models.
MODELS = {
    "Config": [RUST + "target.rs", JAVA + "Target.java"],
    "Needs": [RUST + "plan.rs", JAVA + "Needs.java", JAVA + "ByteClass.java"],
    "Solve": [RUST + "solve/mod.rs", RUST + "solve/direct.rs",
              JAVA + "Solver.java", JAVA + "DirectSolver.java"],
    "Tables": [JAVA + "GroupTable.java"],
    "Pack": [JAVA + "PackTable.java"],
    "Rust.Loop": [RUST + "kernel/mod.rs", RUST + "matches.rs"],
    "Rust.Neon": [RUST + "kernel/neon.rs"],
    "Rust.Avx2": [RUST + "kernel/avx2.rs"],
    "Rust.Avx512": [RUST + "kernel/avx512.rs"],
    "Rust.Portable": [RUST + "kernel/portable.rs"],
    "Csv": ["rust/findchars-csv/src/lib.rs"]
           + [JAVA.replace("libfindchars/src", "libfindchars-csv/src") + "csv/" + f
              for f in ("CsvParser.java", "Csv.java")],
    "Vpa.PrefixScan": [JAVA + "PrefixScan.java"],
    "Vpa.Pushdown": [RUST + "automaton.rs", JAVA + "Automaton.java", JAVA + "AutomatonTable.java"],
    "Java.Loop": [JAVA + "ScanLoop.java", JAVA + "ScanPlan.java", JAVA + "Matches.java"],
}


def digest(path: str) -> str:
    text = (ROOT / path).read_text()
    text = re.split(r"^#\[cfg\(test\)\]\n(?:pub\(crate\) )?mod ", text, flags=re.M)[0]
    lines = (re.sub(r"(^|\s)//.*$", "", line).strip() for line in text.splitlines())
    return hashlib.sha256("\n".join(filter(None, lines)).encode()).hexdigest()[:16]


def main() -> int:
    current = "".join(f"{digest(f)}  {module}  {f}\n" for module, files in MODELS.items() for f in files)
    if "--update" in sys.argv:
        LOCK.write_text(current)
        return 0
    old = set(LOCK.read_text().splitlines())
    changed = [line for line in current.splitlines() if line not in old]
    for line in changed:
        _, module, file = line.split("  ")
        print(f"{file} changed: review lean/Findchars/{module.replace('.', '/')}.lean, then run scripts/lean-sources.py --update")
    return 1 if changed or len(old) != len(current.splitlines()) else 0


sys.exit(main())
