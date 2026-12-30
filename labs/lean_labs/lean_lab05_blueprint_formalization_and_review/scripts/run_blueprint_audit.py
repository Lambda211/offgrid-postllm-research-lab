#!/usr/bin/env python3
"""Runs full DAG topological validation + 100% Lean Blueprint symbol coverage + zero-sorry audit."""
import argparse
import json
import sys
from pathlib import Path

LAB_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(LAB_ROOT.parent.parent / "shared/lean_harness"))

from audit_lean_theory import audit_directory
from blueprint_dag import export_dot, export_markdown, validate_and_sort_dag


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--compile", action="store_true")
    args = ap.parse_args()

    bp_path = LAB_ROOT / "blueprint/dep_graph.json"
    bp = json.loads(bp_path.read_text(encoding="utf-8"))
    order = validate_and_sort_dag(bp)

    out_dir = LAB_ROOT / "outputs"
    export_dot(bp, out_dir / "dep_graph.dot")
    export_markdown(bp, order, out_dir / "blueprint_status.md")

    report = audit_directory(
        lean_dir=LAB_ROOT / "lean",
        blueprint_json=bp_path,
        compile_with_lake=args.compile,
    )
    (out_dir / "audit_report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    bc = report["blueprint_coverage"]
    print(f"=== Lean Lab 05 Blueprint Audit ===")
    print(f"  DAG topological order : {[n['id'] for n in order]}")
    print(f"  Blueprint coverage    : {bc['formalized_nodes']}/{bc['total_nodes']} ({bc['coverage_pct']:.1f}%)")
    assert report["passed"], f"Blueprint audit failed: {report['violations']}"
    print(f"  [PASS] 100% blueprint coverage, zero sorry/admit/custom axioms. Outputs in {out_dir}")


if __name__ == "__main__":
    main()
