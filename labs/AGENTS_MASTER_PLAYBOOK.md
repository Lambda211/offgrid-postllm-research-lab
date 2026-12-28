# Master Agent & Harness Orchestration Playbook (NemoChonk 95B + Kilo Code)

## 1. Booting Your Off-Grid Session (2 Terminals)

```bash
# Terminal 1: Start background local services (Qdrant, MLflow UI, Kiwix, DevDocs)
/srv/lab/scripts/start-local-services.sh

# Terminal 2: Launch NemoChonk 95B
#   Profile A (UD-Q4_K_XL, 100% 64 GB VRAM, fastest daily driver):
/srv/lab/scripts/start-nemochonk-profile-A-vram.sh high
#   OR Profile B (UD-Q8_K_XL + Vision mmproj-BF16 + light RAM offload, for reading PDFs/figures):
/srv/lab/scripts/start-nemochonk-profile-B-q8-offload.sh high

# Optional Terminal 3: Live color-coded reasoning & MCP tool-call monitor (:8081 -> :8080)
/srv/lab/scripts/watch-agent-live.sh
```
*(In Kilo Code, choose provider `local-llama` for direct `:8080` or `local-llama-traced` to stream live `<think>` + tool calls through `:8081`.)*

---

## 2. Mode-to-MCP Routing Matrix (Designing a New Mathematical Theory or ML Architecture)

| Phase | Kilo Code Mode | Local MCP Servers & Tools Invoked | Deliverable |
| :--- | :--- | :--- | :--- |
| **1. Literature & Prior Art** | `theorist` | `search_arxiv_domains`, `read_arxiv_latex`, `search_conferences`, `read_paper_pdf`, `search_papers`, `search_kiwix`, `search_lean_vault` | Exact gap analysis, citations, and existing Lean formalizations in Mathlib/TauCeti |
| **2. Conjecture & Oracle Exploration** | `theorist` + `lab-runner` | `sympy_verify`, `duckdb-datasets` (474M polytopes / Parquet), `jupyter`, `mlflow`, `oracle_bridge.py` | Numerically vetted conjectures, sharp candidate constants, zero-counterexample filter |
| **3. Theory Blueprint & DAG** | `theorist` | `sequential-thinking`, `memory`, `blueprint_dag.py` | Acyclic `blueprint/dep_graph.json` + `blueprint.tex` (leaves $\to$ main theorem) |
| **4. Formal Proof Synthesis** | `lean-prover` | `lean-lsp` (`lean_loogle`, `lean_goal`, `lean_multi_attempt`, `lean_diagnostic_messages`, `lean_local_search`), `lean-explore-local`, `search_lean_vault`, `run_lean_check` | Sorry-free `.lean` library + anti-vacuity instances + sharp boundary counterexamples + `#print axioms` |
| **5. High-Speed Compute & Kernels** | `kernel-smith` | `serena` (LSP across Python/C++/Rust/Haskell), `offgrid-lab-tools` (`gpu_status`, `storage_status`), `local-docs-mcp` (`search_devdocs_index`) | `fp64`-verified Triton/HIP/C++ kernels & profiled ROCm traces |
| **6. Adversarial Soundness & Repro Audit** | `adversarial-reviewer` | `audit_lean_theory.py`, `mlflow`, `git-repo`, `REPRO_CHECKLIST.md`, `THEORY_DESIGN_RUBRIC.md` | Zero-leakage, zero-sorry, zero-custom-axiom, LaTeX-vs-Lean parity sign-off |

---

## 3. Spawning a Brand-New Theory or ML Project From Scratch

* **New Mathlib4 Lean 4 Theory Project (100% Offline):**
  ```bash
  /srv/lab/scripts/new-offline-lean-project.sh /srv/lab/workspace/my_new_theory
  ```
* **New TauCeti-Backed Lean 4 Theory Project (100% Offline, Optimal Transport / Schemes / Analysis):**
  ```bash
  /srv/lab/scripts/new-offline-tauceti-project.sh /srv/lab/workspace/my_tauceti_theory
  ```
* **New ICLR/NeurIPS ML Experiment Repo (with MLflow + LaTeX + Repro Harness):**
  ```bash
  /srv/lab/scripts/new-repro-lab.sh my_new_ml_paper
  ```
