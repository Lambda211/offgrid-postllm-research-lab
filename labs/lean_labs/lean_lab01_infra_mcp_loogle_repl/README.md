# Lean Lab 01 — Exhaustive Offline Lean 4 Infrastructure & Agent Harness Mastery

## Objective
Master every component of your air-gapped Lean 4 mathematical workstation so that searching 1.3M+ local theorems, testing tactic branches in parallel, and auditing axioms become effortless muscle memory.

## Systems Covered
1. **Toolchains & Offline Projects:** `elan` (`/srv/lab/lean/elan`), Master Workspace (`/srv/lab/lean/master-workspace` w/ Mathlib4 + `REPL`), TauCeti Workspace (`/srv/lab/lean/libraries/TauCeti` w/ trusted `.olean` cache), and scaffolders `new-offline-lean-project.sh` / `new-offline-tauceti-project.sh`.
2. **4-Layer Offline Theorem Search (0 GB VRAM):**
   - **Type-pattern search:** `lean_loogle` (local Loogle cache in `/srv/lab/lean/loogle-cache`).
   - **Semantic Mathlib search:** `lean-explore-local` MCP (`--backend local`).
   - **Semantic 58-vault search (~1.3M declarations incl. TauCeti, physlib, hilbert6, optlib, Stat-Lean, carleson):** `search_lean_vault(query, repo_filter)` on loopback Qdrant.
   - **Exact local ripgrep:** `lean_local_search`.
3. **Interactive Proof Verification:** `lean_goal`, `lean_diagnostic_messages`, `lean_multi_attempt`, and standalone `REPL` JSON commands.

## Immediate Run
```bash
# 1. Run full offline Lean infrastructure diagnostic + static audit
python scripts/verify_lean_infra.py

# 2. On your offgrid machine, compile the reference solution against Mathlib4:
(cd /srv/lab/lean/master-workspace && lake env lean /srv/lab/workspace/lean_labs/lean_lab01_infra_mcp_loogle_repl/lean/Solution.lean)
```
