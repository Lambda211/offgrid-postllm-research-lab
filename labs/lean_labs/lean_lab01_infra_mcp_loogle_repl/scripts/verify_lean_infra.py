#!/usr/bin/env python3
"""
Lab 01 Infrastructure Verification Script.
Audits Solution.lean statically (and compiles with `lake env lean` if `--compile` is passed),
plus prints a live health checklist of your offgrid Lean 4 + MCP + Qdrant stack.
"""
import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

LAB_ROOT = Path(__file__).resolve().parent.parent
HARNESS = LAB_ROOT.parent.parent / "shared/lean_harness"
sys.path.insert(0, str(HARNESS))

from audit_lean_theory import audit_directory


def check_bin(name: str, fallback: Path | None = None) -> str:
    p = shutil.which(name)
    if p:
        return f"FOUND ({p})"
    if fallback and fallback.exists():
        return f"FOUND ({fallback})"
    return "NOT DETECTED IN THIS ENV (expected on offgrid Ubuntu machine)"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--compile", action="store_true", help="Compile Solution.lean via `lake env lean`")
    args = ap.parse_args()

    ssd = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
    print("=== Lean Lab 01: Off-Grid Lean 4 Infrastructure Checklist ===")
    print(f"  elan               : {check_bin('elan', ssd / 'lean/elan/bin/elan')}")
    print(f"  lake               : {check_bin('lake', ssd / 'lean/elan/bin/lake')}")
    print(f"  lean               : {check_bin('lean', ssd / 'lean/elan/bin/lean')}")
    print(f"  lean-lsp-mcp       : {check_bin('lean-lsp-mcp', ssd / 'envs/lean-mcp/bin/lean-lsp-mcp')}")
    print(f"  lean-explore       : {check_bin('lean-explore', ssd / 'envs/lean-mcp/bin/lean-explore')}")
    print(f"  master-workspace   : {'READY' if (ssd / 'lean/master-workspace/lakefile.toml').exists() else 'pending/remote'}")
    print(f"  TauCeti vault      : {'READY' if (ssd / 'lean/libraries/TauCeti').exists() else 'pending/remote'}")
    print(f"  Loogle local cache : {'READY' if (ssd / 'lean/loogle-cache').exists() else 'pending/remote'}")

    report = audit_directory(
        lean_dir=LAB_ROOT / "lean",
        allow_sorry_files={"InfraProbe.lean"},
        compile_with_lake=args.compile,
    )
    print(f"  Solution.lean audit: files={report['files_audited']} | decls={report['total_declarations']} | passed={report['passed']}")
    if not report["passed"]:
        print("  Violations:", report["violations"])
        sys.exit(1)
    print("  [PASS] Lean Lab 01 verification complete.")


if __name__ == "__main__":
    main()
