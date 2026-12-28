# Kilo Code Playbook — Lean Lab 03 (Theory Architecture & Abstraction)

1. **Audit & Compile Locally:**
   ```bash
   python scripts/check_theory_api.py
   # On offgrid machine:
   python scripts/check_theory_api.py --compile
   ```
2. **Mode 1 (`theorist`) — Literature-Grounded Generalization:**
   > "Search our offline arXiv vault (`search_arxiv_domains('Banach fixed point quasimetric contractive', category='math.FA')`) and TauCeti (`search_lean_vault('ContractingWith fixedPoint', repo_filter='TauCeti')`). Propose how to generalize `ContractiveSystem` to a *time-varying* sequence of maps $T_n$ with $\sum_n \prod_{j < n} K_j < \infty$."
3. **Mode 2 (`lean-prover`) — Extend the Theory Without Diamonds:**
   > "Add a `TimeVaryingContractiveSystem` structure in `lean/Theory/Defs.lean`, write its `@[simp]` orbit API in `BasicAPI.lean`, prove an explicit Cauchy-sequence bound in `MainTheorems.lean`, and verify with `#print axioms`."
