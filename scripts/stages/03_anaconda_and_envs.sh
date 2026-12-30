#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 3: ANACONDA3 ON SSD + 5 ENVS + CONDA-PACK SNAPSHOTS ON 12 TB HDD
# ==============================================================================
if [[ "$STAGE_ANACONDA_AND_ENVS" -eq 1 ]]; then
  echo ">>> [Stage 3/20] Installing Anaconda3 (SSD) & caching installers/packs (HDD)..."
  ANACONDA_INSTALLER="Anaconda3-2026.07-1-Linux-x86_64.sh"
  INSTALLER_PATH="$CACHE_ROOT/installers/$ANACONDA_INSTALLER"

  if [[ ! -f "$INSTALLER_PATH" && "$PREFER_BACKUP" -eq 1 ]]; then
    CACHED_ANA="$(ls -1 "$CACHE_ROOT/installers/"Anaconda3-*.sh 2>/dev/null | sort -V | tail -n 1 || true)"
    [[ -n "$CACHED_ANA" ]] && INSTALLER_PATH="$CACHED_ANA"
  fi
  if [[ ! -f "$INSTALLER_PATH" ]]; then
    if [[ "$OFFLINE_ONLY" -eq 1 ]]; then
      echo "!!! [OFFLINE-ONLY] No cached Anaconda3-*.sh installer found in $CACHE_ROOT/installers/"
      exit 1
    fi
    curl -fL "https://repo.anaconda.com/archive/$ANACONDA_INSTALLER" -o "$INSTALLER_PATH" || {
      echo "    Exact filename not found; fetching latest Linux-x86_64 Anaconda3 installer..."
      LATEST="$(curl -s https://repo.anaconda.com/archive/ | grep -oE 'Anaconda3-[0-9]{4}\.[0-9]{2}-[0-9]+-Linux-x86_64\.sh' | sort -V | tail -n 1)"
      INSTALLER_PATH="$CACHE_ROOT/installers/$LATEST"
      curl -fL "https://repo.anaconda.com/archive/$LATEST" -o "$INSTALLER_PATH"
    }
  else
    echo "    [BACKUP-RESTORE] Using cached Anaconda3 installer: $INSTALLER_PATH"
  fi

  if [[ ! -d "$ANACONDA_DIR" ]]; then
    bash "$INSTALLER_PATH" -b -p "$ANACONDA_DIR"
  fi

  load_conda
  conda init bash

  export CONDA_PLUGINS_AUTO_ACCEPT_TOS=true
  conda tos accept 2>/dev/null || true

  # Remove unused Anaconda Cloud plugin (fixes Conda 26.9+ CondaSubcommand entry-point warning on air-gapped machines)
  conda remove -y -n base conda-repo-cli 2>/dev/null || true

  conda config --set solver libmamba
  conda config --add channels conda-forge
  conda config --set channel_priority flexible
  conda config --prepend pkgs_dirs "$CONDA_PKGS_DIRS"
  conda config --set auto_activate_base false
  # Prevent sqlite3.OperationalError: database is locked in parallel shard fetcher on HDD (conda-libmamba-solver #924)
  conda config --set repodata_use_shards false 2>/dev/null || true
  conda config --set plugins.use_sharded_repodata false 2>/dev/null || true
  rm -f "$CONDA_PKGS_DIRS"/cache/repodata_shards.db* "$ANACONDA_DIR"/pkgs/cache/repodata_shards.db* 2>/dev/null || true

  if [[ "$OFFLINE_ONLY" -ne 1 ]]; then
    conda install -y -n base conda-pack conda-index mamba || true
  fi

  # Backup-First: Restore all 5 golden Conda environments from HDD conda-pack tarballs if available
  for _pack_env in lab-rocm-torch lab-lrm-rl lab-post-llm lab-scicomp lab-library-mcp; do
    restore_conda_env_from_pack "$_pack_env" || true
  done

  if [[ "$OFFLINE_ONLY" -eq 1 && -d "$CONDA_LOCAL_CHANNEL" ]]; then
    conda config --set offline true 2>/dev/null || true
    conda config --prepend channels "file://$CONDA_LOCAL_CHANNEL" 2>/dev/null || true
  fi
  # 3A. Core PyTorch ROCm + LLM Pretraining/Eval Environment
  if ! conda env list | grep -q "^lab-rocm-torch "; then
    conda create -y -n lab-rocm-torch python=3.12 \
      numpy scipy pandas polars duckdb pyarrow h5py zarr netcdf4 \
      scikit-learn sympy mpmath gmpy2 numba cython numexpr bottleneck \
      networkx matplotlib seaborn plotly \
      jupyterlab ipywidgets tqdm pyyaml rich cmake ninja pybind11
  fi
  if [[ ! -f "$ANACONDA_DIR/envs/lab-rocm-torch/.lab_ready" ]]; then
    conda run -n lab-rocm-torch pip install --cache-dir "$PIP_CACHE_DIR" \
      torch torchvision torchaudio --index-url "$PYTORCH_WHEEL_INDEX"
    conda run -n lab-rocm-torch pip install --cache-dir "$PIP_CACHE_DIR" \
      transformers datasets accelerate peft trl safetensors einops opt-einsum \
      diffusers timm lm-eval mlflow aim tensorboard optuna marimo \
      the-well nanobind maturin fastapi "uvicorn[standard]" websockets \
      huggingface_hub hf_transfer pytest ruff
    touch "$ANACONDA_DIR/envs/lab-rocm-torch/.lab_ready"
  fi

  # 3B. LRM & RLVR Reproduction Environment (DAPO, GRPO, s1, LIMO, Logic-RL)
  if ! conda env list | grep -q "^lab-lrm-rl "; then
    conda create -y -n lab-lrm-rl python=3.12 \
      numpy scipy pandas pyarrow sympy antlr4-python3-runtime \
      matplotlib jupyterlab tqdm ray-default
  fi
  if [[ ! -f "$ANACONDA_DIR/envs/lab-lrm-rl/.lab_ready" ]]; then
    conda run -n lab-lrm-rl pip install --cache-dir "$PIP_CACHE_DIR" \
      torch torchvision torchaudio --index-url "$PYTORCH_WHEEL_INDEX"
    conda run -n lab-lrm-rl pip install --cache-dir "$PIP_CACHE_DIR" \
      transformers datasets accelerate peft trl math-verify latex2sympy2-extended \
      hydra-core omegaconf tensordict codetiming mlflow tensorboard
    touch "$ANACONDA_DIR/envs/lab-lrm-rl/.lab_ready"
  fi

  # 3C. Post-LLM Paradigms (JAX, Dynamical Systems, SNNs, Graphs, Active Inference)
  if ! conda env list | grep -q "^lab-post-llm "; then
    conda create -y -n lab-post-llm python=3.12 \
      numpy scipy sympy networkx scikit-learn matplotlib jupyterlab
  fi
  if [[ ! -f "$ANACONDA_DIR/envs/lab-post-llm/.lab_ready" ]]; then
    conda run -n lab-post-llm pip install --cache-dir "$PIP_CACHE_DIR" \
      torch --index-url "$PYTORCH_WHEEL_INDEX"
    conda run -n lab-post-llm pip install --cache-dir "$PIP_CACHE_DIR" \
      jax flax optax equinox diffrax distrax lineax optimistix einops \
      tinygrad torchdiffeq torch-geometric spikingjelly inferactively-pymdp \
      z3-solver python-sat clingo gymnasium mujoco qutip physics-tenpy pennylane qiskit \
      geomstats pymanopt geoopt POT ott-jax \
      pymatgen ase spglib kymatio finufft chebpy \
      gudhi ripser persim snappy python-flint librosa soundfile ssqueezepy pygsp \
      numpyro blackjax torchsde mapie quimb discopy pyzx setuptools wheel
    # iisignature imports numpy in setup.py without pyproject.toml -> must build with --no-build-isolation
    conda run -n lab-post-llm pip install --cache-dir "$PIP_CACHE_DIR" --no-build-isolation \
      git+https://github.com/bottler/iisignature.git || \
      conda run -n lab-post-llm pip install --cache-dir "$PIP_CACHE_DIR" --no-build-isolation iisignature || true
    touch "$ANACONDA_DIR/envs/lab-post-llm/.lab_ready"
  fi

  # 3D. Exhaustive Python Numerical, Scientific Computing & Optimization Suite (Pure Conda-Forge)
  if ! conda env list | grep -q "^lab-scicomp "; then
    conda create -y -n lab-scicomp python=3.12 \
      numpy scipy pandas polars dask duckdb xarray h5py zarr netcdf4 \
      numba cython numexpr bottleneck cffi pybind11 \
      scikit-learn scikit-image statsmodels xgboost lightgbm catboost \
      sympy mpmath gmpy2 cvxpy ecos scs osqp clarabel highspy pyomo nlopt \
      pymc arviz pingouin pywavelets umap-learn hdbscan shap \
      networkx python-igraph shapely trimesh \
      matplotlib seaborn plotly bokeh altair graphviz \
      jupyterlab spyder marimo optuna
  fi
  if [[ ! -f "$ANACONDA_DIR/envs/lab-scicomp/.lab_ready" ]]; then
    conda run -n lab-scicomp pip install --cache-dir "$PIP_CACHE_DIR" \
      nevergrad nanobind geomstats pymanopt POT python-sat clingo pymatgen ase spglib kymatio finufft chebpy gudhi ripser persim snappy python-flint librosa soundfile ssqueezepy pygsp mapie dowhy || true
    touch "$ANACONDA_DIR/envs/lab-scicomp/.lab_ready"
  fi

  # 3E. Research Library Indexing & Zotero/Qdrant MCP Environment (ROCm PyTorch for fast GPU Qdrant indexing)
  if ! conda env list | grep -q "^lab-library-mcp "; then
    conda create -y -n lab-library-mcp python=3.12 \
      numpy sqlite requests pyyaml tqdm duckdb polars pyarrow
  fi
  if [[ ! -f "$ANACONDA_DIR/envs/lab-library-mcp/.lab_ready" ]]; then
    conda run -n lab-library-mcp pip install --cache-dir "$PIP_CACHE_DIR" \
      torch --index-url "$PYTORCH_WHEEL_INDEX"
    conda run -n lab-library-mcp pip install --cache-dir "$PIP_CACHE_DIR" \
      qdrant-client sentence-transformers pymupdf pylatexenc arxiv bibtexparser \
      openreview-py huggingface_hub hf_transfer requests tqdm \
      mcp fastmcp zotero-mcp-server
    touch "$ANACONDA_DIR/envs/lab-library-mcp/.lab_ready"
  fi

  # Pack golden Conda environments onto the 12 TB HDD for instant offline restore
  for env in lab-rocm-torch lab-lrm-rl lab-post-llm lab-scicomp lab-library-mcp; do
    PACK_OUT="$CACHE_ROOT/conda_packs/${env}.tar.gz"
    if [[ ! -f "$PACK_OUT" ]]; then
      echo "    Packing $env -> $PACK_OUT (HDD)"
      conda pack -n "$env" -o "$PACK_OUT" --ignore-missing-files || true
    fi
  done
fi

