#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 5: MULTI-VERSION LOCAL PYTHON (UV), RUST & JULIA ON SSD
# ==============================================================================
if [[ "$STAGE_PYTHON_UV_AND_RUST_JULIA" -eq 1 ]]; then
  echo ">>> [Stage 5/25] Installing local Python 3.11/3.12/3.13 (uv), Julia, & fast ML envs (SSD; backup-first)..."

  # Try restoring relocatable uv-python, Julia, ml-core, and jax-core directly from HDD backup first
  _UV_PY_RESTORED=0
  restore_from_backup "srv_lab/toolchains/uv-python" "$UV_PYTHON_INSTALL_DIR" "uv Python 3.11-3.13 runtimes" && _UV_PY_RESTORED=1 || true
  if [[ "$_UV_PY_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then
    uv python install 3.11 3.12 3.13
  fi

  _JULIA_RESTORED=0
  if restore_tarball_from_backup "$SSD_BACKUP_DIR/home/juliaup.tar.zst" "$HOME" "Juliaup binaries"; then
    restore_tarball_from_backup "$SSD_BACKUP_DIR/home/julia.tar.zst" "$HOME" "Julia SciML depot" && _JULIA_RESTORED=1 || true
  fi

  # (Full Rust toolchain, CLIs, templates & offline crate vault now live in dedicated Stage 5B: STAGE_RUST_FULL)

  # Julia (Scientific ML, AD, Differential Equations & AMDGPU) — skip online install if restored from backup
  if [[ "$_JULIA_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then
    if ! command -v julia >/dev/null 2>&1; then
      curl -fsSL https://install.julialang.org | sh -s -- -y
    fi
    julia -e 'using Pkg; Pkg.add(["Lux", "Flux", "DifferentialEquations", "StochasticDiffEq", "Zygote", "BenchmarkTools", "Plots", "ITensors", "ITensorMPS", "Manifolds", "Manopt", "GeometricIntegrators", "ApproxFun", "Gridap", "FFTW", "Distributions", "Turing", "Catlab", "Oscar"])' || true
    if [[ -n "$JULIA_GPU_PKG" ]]; then
      julia -e "using Pkg; Pkg.add("$JULIA_GPU_PKG")" || echo "    [INFO] Optional Julia GPU package ($JULIA_GPU_PKG) skipped."
    fi
    julia -e 'using Pkg; Pkg.add("Enzyme")' || echo "    [INFO] Julia Enzyme skipped/partial on current Julia release (use 'juliaup add lts' for full Enzyme.jl support)."
    julia -e 'using Pkg; Pkg.add("TensorCategories")' || echo "    [INFO] Julia TensorCategories skipped/partial due to upstream Oscar version lag."
  fi

  # Primary uv PyTorch/ROCm + Numerical Virtualenv (backup-first; falls back to internet)
  _MLCORE_RESTORED=0
  restore_from_backup "srv_lab/envs/ml-core" "$SSD_ROOT/envs/ml-core" "uv env: ml-core" && _MLCORE_RESTORED=1 || true
  _JAXCORE_RESTORED=0
  restore_from_backup "srv_lab/envs/jax-core" "$SSD_ROOT/envs/jax-core" "uv env: jax-core" && _JAXCORE_RESTORED=1 || true

  if [[ "$_MLCORE_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then
  [[ -d "$SSD_ROOT/envs/ml-core" ]] || uv venv "$SSD_ROOT/envs/ml-core" --python 3.12
  # shellcheck disable=SC1091
  source "$SSD_ROOT/envs/ml-core/bin/activate"

  # 5A. Core ROCm PyTorch + Modern Python 3.12 ML / Numerical Backbone (guaranteed binary wheels)
  uv pip install torch torchvision torchaudio --index-url "$PYTORCH_WHEEL_INDEX"
  uv pip install \
    "numpy>=1.26" scipy "scikit-learn>=1.5" numba cython numexpr bottleneck \
    sympy mpmath gmpy2 cvxpy clarabel osqp scs highspy z3-solver networkx \
    statsmodels pywavelets \
    polars duckdb pyarrow h5py zarr netCDF4 \
    einops opt-einsum timm transformers datasets accelerate peft safetensors \
    huggingface_hub hf_transfer \
    diffusers lm-eval \
    mlflow tensorboard optuna \
    marimo jupyterlab ipywidgets matplotlib seaborn plotly bokeh \
    qdrant-client sentence-transformers faiss-cpu \
    pybind11 nanobind cffi maturin fastapi "uvicorn[standard]" websockets \
    setuptools wheel pytest ruff mypy pyright

  # 5B. Specialized Scientific, Post-LLM & Benchmark Packages (best-effort per group so stale pins never downgrade scikit-learn/numpy)
  # Note: legacy `matbench` (<=0.6) hard-pins scikit-learn==1.0.1 which breaks on Python 3.12 (no numpy.distutils); replaced with `matbench-discovery`.
  uv pip install the-well torch-geometric torchdiffeq spikingjelly inferactively-pymdp tinygrad || true
  uv pip install geomstats pymanopt geoopt POT python-sat clingo || true
  uv pip install pymatgen ase spglib matbench-discovery kymatio finufft chebpy || true
  uv pip install gudhi ripser persim snappy python-flint librosa soundfile ssqueezepy pygsp || true
  uv pip install torchsde mapie quimb discopy pyzx gymnasium mujoco ogbench ray aim || true

  # iisignature imports numpy in setup.py without pyproject.toml -> must build with --no-build-isolation
  uv pip install --no-build-isolation git+https://github.com/bottler/iisignature.git || \
    uv pip install --no-build-isolation iisignature || true

  deactivate
  fi

  # Isolated uv JAX + Flax/Equinox/Diffrax/Lineax/Optimistix environment (fallback if not restored)
  if [[ "$_JAXCORE_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then
    [[ -d "$SSD_ROOT/envs/jax-core" ]] || uv venv "$SSD_ROOT/envs/jax-core" --python 3.12
    uv pip install --python "$SSD_ROOT/envs/jax-core/bin/python" \
      jax flax optax equinox diffrax distrax lineax optimistix brax ott-jax einops matplotlib jupyterlab || true
    uv pip install --python "$SSD_ROOT/envs/jax-core/bin/python" git+https://github.com/google-deepmind/kfac-jax.git || true
    uv pip install --python "$SSD_ROOT/envs/jax-core/bin/python" kymatio finufft numpyro blackjax || true
  fi
fi

