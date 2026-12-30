# Audit & Verification Harnesses

This directory contains all automated audit tools bundled with the workstation so that infrastructure, ML experiments, and formal Lean 4 theories are verifiable offline and in GitHub Actions CI.

## 1. Provisioner & Repository Auditor (`audits/audit_provisioner.py`)
Validates `scripts/setup_offgrid_postllm_lab.sh` and `scripts/setup_12tb_hdd.sh`:
- `bash -n` syntax validation across every shell script in the repository
- Python AST parsing across all 18 embedded `.py` servers/indexers/harvesters and 4 inline Python blocks
- Heredoc backtick safety audit (zero unescaped command substitutions inside `cat << EOF`)
- Embedded 12-Lab archive integrity verification (96 files)
- Functional unit tests for `dual-drive` vs. `single-disk` storage profiles, `amd` / `nvidia` / `cpu` GPU detection, MIT OCW zero-video + zip-slip extraction, and historical NeurIPS/ICLR parsers, plus Stage 25 `scripts/harvest_journals_catalog.py`, `scripts/journals_list.json` (171 journals), and 3-layer arXiv deduplication.

```bash
python3 audits/audit_provisioner.py
```

## 2. ML / Deep Learning Reproducibility Audits (`audits/ml_harness/`)
- **`compute_audit.py`**: Parameter count, forward FLOPs (`fvcore` / `calflops`), and PyTorch GPU+CPU Chrome/Perfetto profiler traces for matched-compute comparisons.
- **`repro_utils.py`**: Deterministic seeding, Git SHA + PyTorch/ROCm/CUDA fingerprinting, and local SQLite MLflow logging.
- **`stats_eval.py`**: Mean ± Std, Interquartile Mean (IQM), 95% stratified bootstrap CIs, paired permutation p-values, publication-ready LaTeX `booktabs` tables, and Matplotlib figures.
- **`REPRO_CHECKLIST.md`**: 8-point ICLR/NeurIPS reproduction & adversarial falsification checklist.

## 3. Lean 4 Formal Theory Audits (`audits/lean_harness/`)
- **`audit_lean_theory.py`**: Audits `.lean` files for `sorry`, `admit`, `axiom`, `native_decide`, `unsafe`, docstring coverage, and optional `lake env lean` compilation with `#print axioms` verification.
- **`blueprint_dag.py`**: Validates formalization blueprint dependency DAGs (acyclicity, missing prerequisites, Lean declaration matching).
- **`oracle_bridge.py`**: Connects numerical/symbolic Python falsification oracles to Lean 4 theorem statements.
- **`THEORY_DESIGN_RUBRIC.md`**: Architectural rubric for clean, Mathlib-grade Lean 4 theory design.
