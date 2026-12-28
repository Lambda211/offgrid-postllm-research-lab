#!/usr/bin/env python3
"""
End-to-End Capstone Pipeline Runner:
  1. Executes empirical probe + generates `paper/theory_validation.pdf`
  2. Validates acyclic blueprint DAG (`blueprint/dep_graph.json`) -> `outputs/dep_graph.dot` & `outputs/blueprint_status.md`
  3. Runs full Lean 4 theory soundness & 100% blueprint coverage audit (plus optional `--compile` via `lake env lean`).
"""
import argparse
import json
import sys
from pathlib import Path

LAB_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(LAB_ROOT.parent.parent / "shared/lean_harness"))
sys.path.insert(0, str(LAB_ROOT / "src"))

from audit_lean_theory import audit_directory
from blueprint_dag import export_dot, export_markdown, validate_and_sort_dag
from numerical_probe import run_probe


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--compile", action="store_true", help="Compile all Lean files via `lake env lean` in master-workspace")
    args = ap.parse_args()

    print("=== Lean Lab 06 Grand Capstone Pipeline ===")
    probe_summary = run_probe()
    print("  [1/3] Numerical probe & figure generated -> paper/theory_validation.pdf")

    bp_path = LAB_ROOT / "blueprint/dep_graph.json"
    bp = json.loads(bp_path.read_text(encoding="utf-8"))
    order = validate_and_sort_dag(bp)
    out_dir = LAB_ROOT / "outputs"
    export_dot(bp, out_dir / "dep_graph.dot")
    export_markdown(bp, order, out_dir / "blueprint_status.md")
    print(f"  [2/3] Blueprint DAG validated ({len(order)} nodes, acyclic) -> outputs/blueprint_status.md")

    report = audit_directory(
        lean_dir=LAB_ROOT / "lean",
        blueprint_json=bp_path,
        compile_with_lake=args.compile,
    )
    (out_dir / "capstone_audit.json").write_text(
        json.dumps({"probe": probe_summary, "audit": report}, indent=2) + "\n", encoding="utf-8"
    )
    bc = report["blueprint_coverage"]
    print(f"  [3/3] Lean Theory Audit: {report['files_audited']} files | {report['total_declarations']} decls | Blueprint {bc['formalized_nodes']}/{bc['total_nodes']} ({bc['coverage_pct']:.1f}%)")
    assert report["passed"], f"Capstone audit failed: {report['violations']}"
    print("  [PASS] Grand Capstone pipeline 100% green!")


if __name__ == "__main__":
    main()
