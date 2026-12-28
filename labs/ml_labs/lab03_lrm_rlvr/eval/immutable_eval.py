"""
IMMUTABLE EVALUATION HARNESS — Lab 03: Deterministic Symbolic Verifier &
GSM-Symbolic Perturbation Benchmark. DO NOT EDIT WHILE TUNING RLVR ALGORITHMS.
"""
import re
import sympy as sp


def extract_boxed_or_last_int(text: str) -> str | None:
    m = re.findall(r"\\boxed\{([^}]+)\}", text)
    if m:
        return m[-1].strip()
    nums = re.findall(r"-?\d+(?:/\d+)?", text)
    return nums[-1] if nums else None


def verify_symbolic_answer(prediction: str, ground_truth: str) -> float:
    """Deterministic SymPy equivalence verifier (returns 1.0 if exact match, else 0.0)."""
    pred = extract_boxed_or_last_int(prediction)
    if pred is None:
        return 0.0
    if pred.strip() == ground_truth.strip():
        return 1.0
    try:
        diff = sp.simplify(sp.sympify(pred) - sp.sympify(ground_truth))
        return 1.0 if diff == 0 else 0.0
    except Exception:
        return 0.0


def build_gsm_symbolic_problems(n: int = 200, seed: int = 42) -> list[dict]:
    import numpy as np

    rng = np.random.default_rng(seed)
    names = ["Alice", "Ben", "Clara", "David", "Elena", "Farid"]
    items = ["notebooks", "apples", "sensors", "marbles", "tiles"]
    probs = []
    for i in range(n):
        a = int(rng.integers(3, 18))
        b = int(rng.integers(2, 9))
        c = int(rng.integers(1, a * b))
        name = names[i % len(names)]
        item = items[i % len(items)]
        ans = a * b - c
        probs.append({
            "id": i,
            "prompt": f"{name} buys {a} boxes with {b} {item} each and gives away {c}. How many remain?",
            "a": a, "b": b, "c": c,
            "answer": str(ans),
        })
    return probs
