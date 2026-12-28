# Kilo Code Playbook — Lean Lab 04 (Computational Oracles $\to$ Lean 4)

1. **Run the Oracle + Static Lean Audit:**
   ```bash
   python src/conjecture_oracle.py
   python ../../shared/lean_harness/audit_lean_theory.py lean
   ```
2. **Mode 1 (`theorist`) — Mine Polytope / Graph Conjectures via DuckDB + SymPy:**
   > "Use `duckdb-datasets` to query 500 rows of `/mnt/lab-hdd/lab-data/datasets/12_vision_3d_geom_graphs/03_combinatorial_geometry/polytopes-4d/*.parquet` and inspect the distribution of Euler numbers $\chi = 2(h^{1,1} - h^{2,1})$. Cross-check mirror-symmetry bounds in our arXiv vault via `search_arxiv_domains('Kreuzer-Skarke reflexive polytopes Hodge', category='math.AG')`."
3. **Mode 2 (`lean-prover`) — Certify a New Sharp Constant:**
   > "Add a 3-variable AM-GM inequality $3xyz \le x^3 + y^3 + z^3$ for $x, y, z \ge 0$ to `src/conjecture_oracle.py`, verify its SymPy factorization, and prove it in `lean/DiscoveredTheorems.lean` using zero `sorry`."
