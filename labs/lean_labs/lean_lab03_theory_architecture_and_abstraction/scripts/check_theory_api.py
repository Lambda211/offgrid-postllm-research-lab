#!/usr/bin/env python3
"""Audits Lean Lab 03 theory modules for zero-sorry, clean declarations, and anti-vacuity instances."""
import argparse
import sys
from pathlib import Path

LAB_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(LAB_ROOT.parent.parent / "shared/lean_harness"))

from audit_lean_theory import audit_directory


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--compile", action="store_true")
    args = ap.parse_args()

    report = audit_directory(LAB_ROOT / "lean", compile_with_lake=args.compile)
    all_names = {d["name"] for dl in report["declarations_by_file"].values() for d in dl}
    for required in ("halfScalingSystem", "quadraticLyapunov", "iterate_contraction", "fixed_point_unique", "energy_geometric_decay"):
        assert required in all_names, f"Missing expected symbol: {required}"
    assert report["passed"], f"Audit failed: {report['violations']}"
    print(f"[PASS] Lean Lab 03 Theory Audit: {report['files_audited']} files, {report['total_declarations']} declarations, anti-vacuity witnesses verified!")


if __name__ == "__main__":
    main()
