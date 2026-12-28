#!/usr/bin/env python3
"""
Lab 02 Reference Tool — Computational Disproof-First Triage.
Mirrors Lean's `by plausible`: tests candidate conjectures numerically BEFORE writing proofs.
"""
import sys
from pathlib import Path

LAB_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(LAB_ROOT.parent.parent / "shared/lean_harness"))

from oracle_bridge import random_falsify


def main() -> None:
    tests = [
        ("conj_A_amgm (all R)", lambda v: 2 * v[0] * v[1] <= v[0] ** 2 + v[1] ** 2 + 1e-12, 2, False),
        ("conj_B_trap (all R — SHOULD FAIL!)", lambda v: (v[0] + v[1]) ** 3 <= 4 * (v[0] ** 3 + v[1] ** 3) + 1e-12, 2, False),
        ("conj_B_repaired (R >= 0)", lambda v: (v[0] + v[1]) ** 3 <= 4 * (v[0] ** 3 + v[1] ** 3) + 1e-12, 2, True),
        ("conj_D_cauchy (all R^4)", lambda v: (v[0] * v[2] + v[1] * v[3]) ** 2 <= (v[0] ** 2 + v[1] ** 2) * (v[2] ** 2 + v[3] ** 2) + 1e-10, 4, False),
    ]
    print("=== Lean Lab 02: Disproof-First Conjecture Triage ===")
    for name, fn, dim, pos_only in tests:
        ok, cex = random_falsify(fn, dim=dim, n_trials=5000, positive_only=pos_only)
        if ok:
            print(f"  [SURVIVED 5,000 probes] {name}")
        else:
            print(f"  [FALSIFIED!]            {name} -> counterexample x = {cex.round(3).tolist()}")

    # Verify the false trap was caught and repaired conjecture survived
    ok_trap, _ = random_falsify(tests[1][1], dim=2, n_trials=2000, positive_only=False)
    ok_rep, _ = random_falsify(tests[2][1], dim=2, n_trials=5000, positive_only=True)
    assert not ok_trap, "Expected conj_B_trap to be falsified!"
    assert ok_rep, "Expected conj_B_repaired to survive!"
    print("  [PASS] Disproof-first triage caught the false conjecture and validated the repair.")


if __name__ == "__main__":
    main()
