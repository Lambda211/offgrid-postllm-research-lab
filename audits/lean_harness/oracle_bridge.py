"""
Computational-Oracle -> Formal-Lean-4 Bridge.
Used by mathematicians in `theorist` + `lean-prover` workflows to:
  1. Numerically falsify candidate inequalities BEFORE attempting a Lean proof (Plausible-style triage).
  2. Verify algebraic identities symbolically with SymPy (`sympy_verify` mirror).
  3. Generate clean Lean 4 theorem stubs with explicit hypotheses ready for `lean-lsp-mcp`.
"""
from typing import Callable

import numpy as np


def random_falsify(
    predicate: Callable[[np.ndarray], bool],
    dim: int,
    domain: tuple[float, float] = (-5.0, 5.0),
    n_trials: int = 20000,
    seed: int = 0,
    positive_only: bool = False,
) -> tuple[bool, np.ndarray | None]:
    """
    Tests `predicate(x)` over `n_trials` random points plus boundary/corner probes.
    Returns (True, None) if no counterexample found, or (False, counterexample_vector).
    """
    rng = np.random.default_rng(seed)
    lo, hi = (max(1e-6, domain[0]), domain[1]) if positive_only else domain
    # Edge & stress probes (zeros, ones, small eps, large values)
    special = [
        np.full(dim, lo),
        np.full(dim, hi),
        np.ones(dim),
        np.linspace(lo, hi, dim),
    ]
    if not positive_only:
        special.append(np.zeros(dim))
    for x in special:
        if not predicate(x):
            return False, x

    samples = rng.uniform(lo, hi, size=(n_trials, dim))
    for x in samples:
        if not predicate(x):
            return False, x
    return True, None


def emit_lean_theorem_stub(name: str, binders: str, statement: str, doc: str = "") -> str:
    doc_block = f"/-- {doc} -/\n" if doc else ""
    return f"{doc_block}theorem {name} {binders} :\n    {statement} := by\n  sorry\n"
