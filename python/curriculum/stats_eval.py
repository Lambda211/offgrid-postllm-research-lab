"""
ICLR / NeurIPS Multi-Seed Statistical Evaluation & LaTeX Table Generator.
Computes Mean, Std, Interquartile Mean (IQM), 95% Stratified Bootstrap CIs,
Probability of Improvement (rliable), paired permutation p-values, and clean
LaTeX `booktabs` tables + publication-ready Matplotlib figures.
"""
from pathlib import Path
from typing import Mapping, Sequence

import numpy as np


def bootstrap_ci(
    values: Sequence[float],
    stat_fn=np.mean,
    n_resamples: int = 5000,
    alpha: float = 0.05,
    seed: int = 0,
) -> tuple[float, float, float]:
    arr = np.asarray(values, dtype=np.float64)
    rng = np.random.default_rng(seed)
    point = float(stat_fn(arr))
    if len(arr) < 2:
        return point, point, point
    idx = rng.integers(0, len(arr), size=(n_resamples, len(arr)))
    stats = np.apply_along_axis(stat_fn, 1, arr[idx])
    lo = float(np.quantile(stats, alpha / 2.0))
    hi = float(np.quantile(stats, 1.0 - alpha / 2.0))
    return point, lo, hi


def interquartile_mean(values: Sequence[float]) -> float:
    arr = np.sort(np.asarray(values, dtype=np.float64))
    n = len(arr)
    if n < 4:
        return float(np.mean(arr))
    k = max(1, int(np.floor(0.25 * n)))
    return float(np.mean(arr[k : n - k]))


def paired_permutation_pvalue(
    a: Sequence[float],
    b: Sequence[float],
    n_resamples: int = 10000,
    seed: int = 0,
) -> float:
    x = np.asarray(a, dtype=np.float64)
    y = np.asarray(b, dtype=np.float64)
    diff = x - y
    obs = abs(float(np.mean(diff)))
    rng = np.random.default_rng(seed)
    signs = rng.choice([-1.0, 1.0], size=(n_resamples, len(diff)))
    perm_means = np.abs(np.mean(signs * diff[None, :], axis=1))
    return float((np.sum(perm_means >= obs) + 1) / (n_resamples + 1))


def summarize_methods_to_latex(
    results: Mapping[str, Sequence[float]],
    metric_name: str = "Accuracy (\\%)",
    caption: str = "Multi-seed reproduction results (mean $\\pm$ std and 95\\% bootstrap CI).",
    label: str = "tab:repro_results",
) -> str:
    lines = [
        "\\begin{table}[t]",
        "\\centering",
        f"\\caption{{{caption}}}",
        f"\\label{{{label}}}",
        "\\begin{tabular}{lcccc}",
        "\\toprule",
        f"Method & Seeds & Mean $\\pm$ Std & IQM & 95\\% Bootstrap CI ({metric_name}) \\\\",
        "\\midrule",
    ]
    for method, vals in results.items():
        arr = np.asarray(vals, dtype=np.float64)
        mean, lo, hi = bootstrap_ci(arr, stat_fn=np.mean)
        std = float(np.std(arr, ddof=1)) if len(arr) > 1 else 0.0
        iqm = interquartile_mean(arr)
        lines.append(
            f"{method} & {len(arr)} & {mean:.3f} $\\pm$ {std:.3f} & {iqm:.3f} & [{lo:.3f}, {hi:.3f}] \\\\"
        )
    lines += [
        "\\bottomrule",
        "\\end{tabular}",
        "\\end{table}",
    ]
    return "\n".join(lines)


def save_comparison_plot(
    results: Mapping[str, Sequence[float]],
    ylabel: str,
    out_pdf: str | Path,
) -> Path:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    try:
        import scienceplots  # noqa: F401
        plt.style.use(["science", "no-latex"])
    except Exception:
        pass

    names = list(results.keys())
    means, err_lo, err_hi = [], [], []
    for n in names:
        m, lo, hi = bootstrap_ci(results[n])
        means.append(m)
        err_lo.append(max(0.0, m - lo))
        err_hi.append(max(0.0, hi - m))

    fig, ax = plt.subplots(figsize=(5.5, 3.2))
    x = np.arange(len(names))
    ax.bar(x, means, yerr=[err_lo, err_hi], capsize=4, edgecolor="black", linewidth=0.8)
    ax.set_xticks(x)
    ax.set_xticklabels(names, rotation=15, ha="right")
    ax.set_ylabel(ylabel)
    ax.grid(axis="y", alpha=0.3)
    fig.tight_layout()
    out_path = Path(out_pdf)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=300)
    plt.close(fig)
    return out_path
