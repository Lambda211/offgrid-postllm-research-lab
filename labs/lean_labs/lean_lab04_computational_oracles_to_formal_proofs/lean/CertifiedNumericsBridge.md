# Bridging Floating-Point Bounds to Certified Lean 4 Proofs (`leancert`)

When your numerical oracle discovers a **transcendental** inequality (involving `exp`, `log`, `sin`, `cos`, e.g., Pinsker's inequality or log-sum-exp smoothing bounds):
1. Use `src/conjecture_oracle.py` + `sympy_verify` MCP to locate the exact sharp constant and verify no counterexamples exist.
2. For polynomial/rational certificates, close directly in `master-workspace` with `nlinarith` / `positivity` / `field_simp` (as in `DiscoveredTheorems.lean`).
3. For transcendental compact-interval bounds, run inside `/srv/lab/lean/libraries/leancert` (already prebuilt in Stage 11) to obtain a kernel-checked interval arithmetic proof with zero floating-point trust assumptions.
