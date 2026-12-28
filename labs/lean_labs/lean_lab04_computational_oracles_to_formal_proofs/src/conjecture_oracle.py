#!/usr/bin/env python3
"""
Lean Lab 04 Reference Solution — Computational Conjecture Discovery & Sharp Constant Oracle.
1. Numerically estimates sharp constants for 3 candidate inequalities/identities.
2. Symbolically verifies algebraic certificates using SymPy.
3. Emits clean Lean 4 theorem stubs into outputs/generated_stubs.lean matching lean/DiscoveredTheorems.lean.
"""
import sys
from pathlib import Path

import numpy as np
import sympy as sp

LAB_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(LAB_ROOT.parent.parent / "shared/lean_harness"))

from oracle_bridge import emit_lean_theorem_stub, random_falsify


def main() -> None:
    print("=== Lean Lab 04: Computational Math Oracle -> Lean 4 Certification ===")

    # 1. Discover sharp constant C in: x*y <= C * (a*x^2 + y^2/a) for a > 0
    rng = np.random.default_rng(7)
    x = rng.normal(size=20000)
    y = rng.normal(size=20000)
    a = rng.uniform(0.1, 10.0, size=20000)
    ratios = (x * y) / (a * x**2 + (y**2) / a + 1e-12)
    emp_C = float(np.max(ratios))
    print(f"  [Oracle 1] Empirical sharp constant for x*y <= C*(a*x^2 + y^2/a): C_emp = {emp_C:.6f} (conjectured exact: 1/2)")

    # Symbolic certificate via SymPy
    sx, sy, sa = sp.symbols("x y a", real=True, positive=True)
    cert1 = sp.simplify(sp.Rational(1, 2) * (sa * sx**2 + sy**2 / sa) - sx * sy)
    cert1_factored = sp.factor(cert1)
    print(f"  [SymPy  1] Non-negative certificate: {cert1_factored}")
    assert sp.simplify(cert1 - (sa * sx - sy) ** 2 / (2 * sa)) == 0

    # 2. Discover sharp constant for discrete quadratic contraction:
    #    For 0 <= L, 0 <= eta <= 1/L, (1 - eta*L)^2 <= 1 - eta*L
    ok_damping, cex = random_falsify(
        lambda v: (1.0 - v[0]) ** 2 <= 1.0 - v[0] + 1e-12,
        dim=1, domain=(0.0, 1.0), n_trials=5000, positive_only=True,
    )
    assert ok_damping, f"Unexpected counterexample: {cex}"
    print("  [Oracle 2] Survived 5,000 probes: (1 - t)^2 <= 1 - t on [0, 1] (sharp!)")

    # 3. Spectral lower bound on 2-regular cycle graph C_n algebraic connectivity:
    #    lambda_2(C_n) = 2 - 2*cos(2*pi/n) >= 4 / n^2 * pi^2 * ... (check exact small n=4: lambda_2 = 2)
    for n in (4, 6, 8, 12):
        A = np.zeros((n, n))
        for i in range(n):
            A[i, (i + 1) % n] = 1.0
            A[i, (i - 1) % n] = 1.0
        L_mat = 2.0 * np.eye(n) - A
        eigs = np.sort(np.linalg.eigvalsh(L_mat))
        lam2 = float(eigs[1])
        exact = 2.0 - 2.0 * np.cos(2.0 * np.pi / n)
        assert abs(lam2 - exact) < 1e-10
    print("  [Oracle 3] Verified cycle graph Laplacian Fiedler eigenvalue lambda_2(C_n) = 2 - 2*cos(2*pi/n) for n=4,6,8,12.")

    # Emit Lean 4 theorem stubs automatically
    stubs = [
        "import Mathlib.Tactic\n\nnamespace OracleStubs\n",
        emit_lean_theorem_stub(
            "weighted_amgm_sharp",
            "(x y a : ℝ) (ha : 0 < a)",
            "x * y ≤ (1 / 2 : ℝ) * (a * x ^ 2 + y ^ 2 / a)",
            "Oracle-discovered sharp weighted AM-GM inequality (C = 1/2).",
        ),
        emit_lean_theorem_stub(
            "unit_interval_damping_sq",
            "(t : ℝ) (h0 : 0 ≤ t) (h1 : t ≤ 1)",
            "(1 - t) ^ 2 ≤ 1 - t",
            "Quadratic step contraction factor on [0, 1].",
        ),
        "end OracleStubs\n",
    ]
    out_stub = LAB_ROOT / "outputs/generated_stubs.lean"
    out_stub.parent.mkdir(parents=True, exist_ok=True)
    out_stub.write_text("\n".join(stubs), encoding="utf-8")
    print(f"  [OK] Emitted Lean 4 theorem stubs -> {out_stub}")


if __name__ == "__main__":
    main()
