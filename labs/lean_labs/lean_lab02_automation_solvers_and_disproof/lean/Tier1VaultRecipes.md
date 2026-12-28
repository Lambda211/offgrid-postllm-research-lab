# Offline Tier-1 Solver Vault Recipes (`/srv/lab/lean/libraries/`)

Because `duper`, `lean-smt`, `leancert`, and `cslib` pin their own Lean/Mathlib releases, your provisioner built each in its own isolated directory under `/srv/lab/lean/libraries/`. Use them offline like this:

1. **Duper + Zipperposition (Superposition First-Order ATP):**
   ```bash
   cd /srv/lab/lean/libraries/duper
   printf 'import Duper\nexample (P Q : Prop) (h : P → Q) (hp : P) : Q := by duper [*]\n' | lake env lean --stdin
   ```
2. **lean-smt + Z3/CVC5 (Bitvectors, Linear/Real Arithmetic, Uninterpreted Functions):**
   ```bash
   cd /srv/lab/lean/libraries/lean-smt
   # Run inside lean-smt workspace with `smt` tactic (backed by offline `/usr/bin/cvc5` & `/usr/bin/z3`)
   ```
3. **LeanCert (Certified Interval Arithmetic for Transcendental Real Bounds `exp`, `log`, `sin`):**
   ```bash
   cd /srv/lab/lean/libraries/leancert
   # Certifies numerical inequalities like `exp x ≥ 1 + x + x^2/2` on compact intervals without hand-Taylor epsilons!
   ```
4. **Pantograph / LeanDojo-v2 (Programmatic Proof Search & Tree Expansion):**
   - Located at `/srv/lab/lean/libraries/Pantograph` and `/srv/lab/lean/libraries/LeanDojo-v2` for driving custom NemoChonk best-first proof search scripts.
