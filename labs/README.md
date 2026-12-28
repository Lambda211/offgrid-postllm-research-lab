# Off-Grid Research Workstation — Complete 12-Lab Mastery Suite
**(6 ML/Deep Learning ICLR/NeurIPS Labs + 6 Lean 4 Mathematical Theory-Design Labs)**

Designed specifically for your dual-drive air-gapped workstation (`2x AMD Radeon AI PRO R9700 64 GB VRAM`, `96 GB RAM`, `2 TB SSD /srv/lab`, `12 TB HDD /mnt/lab-hdd/lab-data`, **NemoChonk 95B**, **Kilo Code**, **Qdrant CPU RAG**, and **Lean 4 / Mathlib4 / TauCeti**).

---

## Quickstart on Your Off-Grid Machine

```bash
# 1. Extract directly anywhere (e.g. ~/Downloads or /srv/lab)
tar -xzf offgrid_mastery_labs.tar.gz
cd offgrid_mastery_labs

# 2. Deploy all 12 labs into /srv/lab/workspace/{ml_labs,lean_labs}
#    (wires Git, Kilo Code & VS Code MCP configs, ICLR/NeurIPS LaTeX templates & Lean MCPs)
./deploy_to_offgrid_lab.sh

# 3. Start local loopback services (Qdrant :6333, MLflow :5000, Kiwix :8088, DevDocs :9292)
/srv/lab/scripts/start-local-services.sh

# 4. Smoke-test ALL 12 labs end-to-end (~30 seconds)
conda activate lab-rocm-torch
./run_all_smoke_tests.sh --workspace /srv/lab/workspace
```

*(Add `--compile-lean` to `run_all_smoke_tests.sh` on your off-grid machine to also compile every `.lean` solution against your local Mathlib4 cache via `lake env lean`!)*

---

## Track 1 — ML / Deep Learning Researcher Track (`ml_labs/`, ICLR & NeurIPS Standard)

| Lab | Folder | Core Reproduction & Systems Mastered |
| :--- | :--- | :--- |
| **ML Lab 01** | `ml_labs/lab01_sequence_probing` | **MQAR / Zoology / MAD:** Causal Attention vs. Gated Conv vs. Diagonal SSM + 95% bootstrap CIs + paired permutation tests |
| **ML Lab 02** | `ml_labs/lab02_matched_flops_lm` | **Matched-FLOPs LM & ROCm Kernels:** GPT-2 vs. RoPE+RMSNorm+SwiGLU+GQA on TinyStories + `fp64` kernel equivalence check + ROCm Chrome profiler trace |
| **ML Lab 03** | `ml_labs/lab03_lrm_rlvr` | **LRM Post-Training (RLVR):** GRPO vs. DAPO (Clip-Higher + Dynamic Sampling) with deterministic **SymPy** reward verifier |
| **ML Lab 04** | `ml_labs/lab04_graphs_3d_geom` | **Beyond-1-WL Graphs & 3D Geometry:** 1-WL GIN vs. RWSE-GNN on 4-regular CSL graphs + exact Discrete Gauss–Bonnet & Euler characteristic on 3D meshes |
| **ML Lab 05** | `ml_labs/lab05_physics_pde_fno` | **Scientific ML (The Well PDEs):** 2D Fourier Neural Operator (`FNO2d`) vs. Local CNN on Gray–Scott PDEs using official **VRMSE** rollout metric |
| **ML Lab 06** | `ml_labs/lab06_capstone_audit_lean` | **ML Capstone:** Spectral-Norm Lipschitz Residual Stability + zero-leakage adversarial audit + formal Lean 4 composition bound + compilable LaTeX report |

---

## Track 2 — Mathematician & Formal Theory-Design Track (`lean_labs/`, Lean 4 + All Agents/Harnesses)

| Lab | Folder | Focus (Infra vs. Theorist) & Harnesses Mastered |
| :--- | :--- | :--- |
| **Lean Lab 01** | `lean_labs/lean_lab01_infra_mcp_loogle_repl` | **Infra Mastery:** `elan`, offline `lake`, `lean-lsp-mcp` (`lean_goal`, `lean_multi_attempt`, `lean_diagnostic_messages`), local `Loogle`, `lean-explore-local`, Qdrant `search_lean_vault` (58+ vaults / 1.3M decls), and `#print axioms` |
| **Lean Lab 02** | `lean_labs/lean_lab02_automation_solvers_and_disproof` | **Automation & Disproof-First:** Falsify false conjectures FIRST (`Plausible` + Python oracle), close true theorems with `omega`/`linarith`/`nlinarith`/`ring`/`positivity`/`aesop`, plus offline recipes for Tier-1 `duper`, `lean-smt`, `leancert`, and `Pantograph` |
| **Lean Lab 03** | `lean_labs/lean_lab03_theory_architecture_and_abstraction` | **Theory Architecture:** `structure` vs. `class`, diamond-free hierarchies, `@[simp]` hygiene, anti-vacuity witnesses, and 5 classic Lean 4 anti-patterns (`AntiPatterns.lean`) |
| **Lean Lab 04** | `lean_labs/lean_lab04_computational_oracles_to_formal_proofs` | **Working Theorist Loop:** Pair SymPy (`sympy_verify`), SageMath (`lab-sagemath`), DuckDB (474M Kreuzer–Skarke polytopes), and numerical probes to discover sharp constants, auto-emit Lean stubs, and certify formally |
| **Lean Lab 05** | `lean_labs/lean_lab05_blueprint_formalization_and_review` | **Blueprint DAG & `TauCetiReview` Audit:** Author `blueprint.tex` + `dep_graph.json`, validate acyclic topological order, verify 100% Lean symbol coverage, zero `sorry`, and LaTeX-vs-Lean parity |
| **Lean Lab 06** | `lean_labs/lean_lab06_frontier_theory_capstone` | **Grand Theory Capstone:** Complete template for designing a brand-new cross-domain mathematical theory (`Defs`, `Lemmas`, `MainTheorem`, sharp `Counterexamples`, `Audit`, empirical `numerical_probe.py`, and compilable `paper/theory_paper.tex`) |

---

## Shared Reusable Harnesses (`shared/`)
* **`shared/ml_harness/`:** `repro_utils.py`, `compute_audit.py`, `stats_eval.py`, `REPRO_CHECKLIST.md`
* **`shared/lean_harness/`:** `audit_lean_theory.py`, `blueprint_dag.py`, `oracle_bridge.py`, `THEORY_DESIGN_RUBRIC.md`
* **`AGENTS_MASTER_PLAYBOOK.md`:** Complete agent-mode routing table for orchestrating **NemoChonk 95B** across all 6 Kilo Code modes and 14+ local MCP servers.
