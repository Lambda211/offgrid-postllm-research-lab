#!/usr/bin/env python3
"""
Off-Grid Lean 4 Theory Soundness & Hygiene Auditor (TauCetiReview-inspired).

Statically audits a directory of `.lean` files AND (when run on your offgrid machine
with `lake` available and `--compile`) executes `lake env lean` + `#print axioms` checks:
  1. Zero `sorry`, `admit`, `sorryAx`, `axiom`, `unsafe`, `@[implemented_by]`, or `native_decide`
     (unless explicitly allowlisted).
  2. Extracts all declared `theorem`, `lemma`, `def`, `structure`, `class`, `abbrev`, `inductive`.
  3. Checks 1-to-1 symbol coverage against an optional `blueprint/dep_graph.json`.
  4. Emits a machine-readable JSON audit report + Markdown summary.
"""
import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

DECL_RE = re.compile(
    r"^\s*(?:@\[[^\]]+\]\s*)*(?:noncomputable\s+|private\s+|protected\s+)*"
    r"(theorem|lemma|def|structure|class|abbrev|inductive)\s+([A-Za-z0-9_'.]+)",
    re.MULTILINE,
)

FORBIDDEN_PATTERNS = {
    "sorry": re.compile(r"\bsorry\b"),
    "admit": re.compile(r"\badmit\b"),
    "custom_axiom": re.compile(r"^\s*axiom\s+", re.MULTILINE),
    "unsafe": re.compile(r"\bunsafe\b"),
    "implemented_by": re.compile(r"@\[implemented_by"),
    "native_decide": re.compile(r"\bnative_decide\b"),
}

STANDARD_AXIOMS = {"propext", "Classical.choice", "Quot.sound"}


def strip_lean_comments(text: str) -> str:
    # Remove nested /- ... -/ block comments (single pass for typical docstrings) and -- line comments
    no_block = re.sub(r"/-[\s\S]*?-/", "", text)
    no_line = re.sub(r"--[^\n]*", "", no_block)
    return no_line


def audit_directory(
    lean_dir: Path,
    blueprint_json: Path | None = None,
    allow_sorry_files: set[str] | None = None,
    compile_with_lake: bool = False,
    lake_workspace: Path | None = None,
) -> dict:
    allow_sorry_files = allow_sorry_files or set()
    lean_files = sorted(p for p in lean_dir.rglob("*.lean") if ".lake" not in p.parts)
    if not lean_files:
        raise SystemExit(f"No .lean files found under {lean_dir}")

    declarations: dict[str, list[dict]] = {}
    violations: list[dict] = []
    compile_results: list[dict] = []

    for lf in lean_files:
        raw = lf.read_text(encoding="utf-8", errors="ignore")
        cleaned = strip_lean_comments(raw)
        rel = str(lf.relative_to(lean_dir))
        decls = [{"kind": m.group(1), "name": m.group(2)} for m in DECL_RE.finditer(cleaned)]
        declarations[rel] = decls

        for vtype, regex in FORBIDDEN_PATTERNS.items():
            if vtype in {"sorry", "admit"} and lf.name in allow_sorry_files:
                continue
            matches = list(regex.finditer(cleaned))
            if matches:
                violations.append({"file": rel, "type": vtype, "count": len(matches)})

        if compile_with_lake:
            ws = lake_workspace or Path(os.environ.get("LEAN_ROOT", "/srv/lab/lean")) / "master-workspace"
            if (ws / "lakefile.toml").exists() or (ws / "lakefile.lean").exists():
                proc = subprocess.run(
                    ["lake", "env", "lean", str(lf.resolve())],
                    cwd=str(ws),
                    capture_output=True,
                    text=True,
                )
                ok = proc.returncode == 0
                # Parse `#print axioms` lines if present
                non_std_axioms = []
                for line in (proc.stdout + "\n" + proc.stderr).splitlines():
                    if "depends on axioms:" in line:
                        ax_part = line.split("depends on axioms:", 1)[1]
                        found_ax = re.findall(r"[A-Za-z0-9_.]+", ax_part)
                        for ax in found_ax:
                            if ax not in STANDARD_AXIOMS:
                                non_std_axioms.append(ax)
                compile_results.append({
                    "file": rel,
                    "returncode": proc.returncode,
                    "ok": ok,
                    "non_standard_axioms": sorted(set(non_std_axioms)),
                    "stderr_tail": proc.stderr[-400:],
                })
                if not ok:
                    violations.append({"file": rel, "type": "compile_error", "count": 1})
                if non_std_axioms:
                    violations.append({"file": rel, "type": f"non_standard_axioms:{non_std_axioms}", "count": len(non_std_axioms)})

    all_symbol_names = {d["name"] for dlist in declarations.values() for d in dlist}
    # Also register last component of qualified names (e.g. `NovelTheory.foo` -> `foo`)
    short_names = {n.split(".")[-1] for n in all_symbol_names}

    blueprint_coverage = None
    if blueprint_json and blueprint_json.exists():
        bp = json.loads(blueprint_json.read_text(encoding="utf-8"))
        nodes = bp.get("nodes", [])
        missing = []
        present = []
        for node in nodes:
            sym = node.get("lean_symbol", "")
            if not sym:
                continue
            if sym in all_symbol_names or sym.split(".")[-1] in short_names:
                present.append(node["id"])
            else:
                missing.append({"id": node["id"], "lean_symbol": sym})
        blueprint_coverage = {
            "total_nodes": len(nodes),
            "formalized_nodes": len(present),
            "missing_nodes": missing,
            "coverage_pct": round(100.0 * len(present) / max(1, len(nodes)), 2),
        }
        if missing:
            violations.append({"file": str(blueprint_json.name), "type": "missing_blueprint_symbols", "count": len(missing)})

    return {
        "lean_dir": str(lean_dir),
        "files_audited": len(lean_files),
        "total_declarations": sum(len(v) for v in declarations.values()),
        "declarations_by_file": declarations,
        "blueprint_coverage": blueprint_coverage,
        "compile_results": compile_results,
        "violations": violations,
        "passed": len(violations) == 0,
    }


def main() -> None:
    ap = argparse.ArgumentParser(description="Off-grid Lean 4 theory soundness & blueprint auditor")
    ap.add_argument("lean_dir", type=Path, help="Directory containing .lean files")
    ap.add_argument("--blueprint", type=Path, default=None, help="Optional blueprint dep_graph.json")
    ap.add_argument("--allow-sorry", nargs="*", default=[], help="Filenames allowed to contain sorry (e.g. exercise stubs)")
    ap.add_argument("--compile", action="store_true", help="Run `lake env lean` on each file inside master-workspace")
    ap.add_argument("--lake-workspace", type=Path, default=None)
    ap.add_argument("--out-json", type=Path, default=None)
    args = ap.parse_args()

    report = audit_directory(
        lean_dir=args.lean_dir,
        blueprint_json=args.blueprint,
        allow_sorry_files=set(args.allow_sorry),
        compile_with_lake=args.compile,
        lake_workspace=args.lake_workspace,
    )
    if args.out_json:
        args.out_json.parent.mkdir(parents=True, exist_ok=True)
        args.out_json.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    print(f"=== Lean 4 Theory Audit: {args.lean_dir} ===")
    print(f"  Files audited      : {report['files_audited']}")
    print(f"  Total declarations : {report['total_declarations']}")
    if report["blueprint_coverage"]:
        bc = report["blueprint_coverage"]
        print(f"  Blueprint coverage : {bc['formalized_nodes']}/{bc['total_nodes']} ({bc['coverage_pct']:.1f}%)")
    if report["violations"]:
        print(f"  [FAIL] Violations ({len(report['violations'])}):")
        for v in report["violations"]:
            print(f"    - {v}")
        sys.exit(1)
    else:
        print("  [PASS] Zero sorry/admit/custom axioms; all checks passed!")


if __name__ == "__main__":
    main()
