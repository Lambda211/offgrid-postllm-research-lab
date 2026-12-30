#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 15: OFFLINE MIRRORS ON 12 TB HDD (ZSTD DOCKER, PYTHON WHEELS, VSIX)
# ==============================================================================
if [[ "$STAGE_OFFLINE_MIRRORS" -eq 1 ]]; then
  echo ">>> [Stage 15/20] Caching zstd Docker images, Python wheelhouse, & VS Code backups -> HDD ($CACHE_ROOT)..."

  IMAGES=(
    "$PYTORCH_DOCKER_IMAGE"
    "ghcr.io/all-hands-ai/openhands:latest"
    "qdrant/qdrant:latest"
    "gitea/gitea:latest"
    "ghcr.io/kiwix/kiwix-serve:latest"
    "ghcr.io/freecodecamp/devdocs:latest"
    "dolfinx/dolfinx:stable"
  )
  for img in "${IMAGES[@]}"; do
    if restore_docker_image_offline "$img"; then
      echo "    [OK] Docker image ready from local HDD mirror: $img"
    elif [[ "$OFFLINE_ONLY" -ne 1 ]]; then
      echo "    Pulling $img ..."
      if docker pull "$img"; then
        safe_name="$(echo "$img" | tr '/:' '__')"
        docker save "$img" | zstd -T0 -q -o "$DOCKER_IMAGES_DIR/${safe_name}.tar.zst"
      fi
    fi
  done

  if [[ "$OFFLINE_ONLY" -ne 1 ]]; then
    "$SSD_ROOT/envs/ml-core/bin/pip" download -d "$CACHE_ROOT/wheels" \
      numpy scipy numba cython sympy mpmath gmpy2 cvxpy clarabel osqp scs highspy \
      statsmodels scikit-learn pandas polars duckdb h5py zarr \
      einops datasets transformers accelerate mlflow optuna \
      pybind11 nanobind pytest ruff || true
  fi

  if command -v code >/dev/null 2>&1; then
    # Warn if VS Code was installed via Snap (breaks H5Web WebGL & /mnt/lab-hdd access)
    if command -v snap >/dev/null 2>&1 && snap list code >/dev/null 2>&1; then
      echo "!!! WARNING: VS Code appears to be installed as a Snap package."
      echo "    For air-gapped HDF5 WebGL (H5Web) & /mnt/lab-hdd access, strongly prefer the official .deb package!"
    fi

    # 49 Curated Offline VS Code Extensions (Languages, Debugging, HDF5/Parquet/SQLite, Diagrams, Lean 4, LaTeX)
    EXTENSIONS=(
      # Core Agents & Python / Notebooks
      "kilocode.kilo-code"
      "ms-python.python"
      "ms-python.debugpy"
      "detachhead.basedpyright"
      "charliermarsh.ruff"
      "ms-toolsai.jupyter"
      "marimo-team.vscode-marimo"
      # C/C++, Rust, Haskell, Julia, Fortran, Lean 4 & Configs
      "llvm-vs-code-extensions.vscode-clangd"
      "ms-vscode.cmake-tools"
      "vadimcn.vscode-lldb"
      "haskell.haskell"
      "justusadam.language-haskell"
      "rust-lang.rust-analyzer"
      "fill-labs.dependi"
      "DrBlury.protobuf-vsc"
      "nefrob.vscode-just-syntax"
      "ms-vscode.makefile-tools"
      "julialang.language-julia"
      "fortran-lang.linter-gfortran"
      "leanprover.lean4"
      "tamasfe.even-better-toml"
      "redhat.vscode-yaml"
      # Scientific Data, Binary & DB Inspection (HDF5/The Well, Parquet, SQLite, GGUF)
      "h5web.vscode-h5web"
      "ms-toolsai.datawrangler"
      "dvirtz.parquet-viewer"
      "qwtel.sqlite-viewer"
      "mechatroner.rainbow-csv"
      "ms-vscode.hexeditor"
      # Writing, Architecture Diagrams, Git, Docker & Inline Diagnostics
      "james-yu.latex-workshop"
      "bierner.markdown-mermaid"
      "shd101wyy.markdown-preview-enhanced"
      "pomdtr.excalidraw-editor"
      "ms-azuretools.vscode-docker"
      "eamodio.gitlens"
      "mhutchie.git-graph"
      "usernamehw.errorlens"
      # JavaScript / TypeScript, Three.js, Shaders (GLSL & WGSL), & 3D Asset Inspection
      "biomejs.biome"
      "vitest.explorer"
      "bradlc.vscode-tailwindcss"
      "yoavbls.pretty-ts-errors"
      "raczzalan.webgl-glsl-editor"
      "dtoplak.vscode-glsllint"
      "slevesque.shader"
      "PolyMeilex.wgsl"
      "nolanderc.glasgow"
      "cesium.gltf-vscode"
      "OHZIInteractiveStudio.ohzi-vscode-glb-viewer"
      "humao.rest-client"
      "banacorn.agda-mode"
    )
    _VSCODE_EXT_RESTORED=0
    if restore_tarball_from_backup "$CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz" "$HOME/.vscode" "49 VS Code Extensions"; then
      _VSCODE_EXT_RESTORED=1
    fi
    if [[ "$_VSCODE_EXT_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then
      for ext in "${EXTENSIONS[@]}"; do
        code --install-extension "$ext" || true
      done
    fi

    # Safely merge offline zero-telemetry / zero-network settings into VS Code User settings.json
    mkdir -p "$HOME/.config/Code/User"
    "$SSD_ROOT/envs/agents/bin/python" "$PYTHON_DIR/tools/merge_vscode_settings.py"

    tar -czf "$CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz" -C "$HOME/.vscode" extensions || true
    echo ">>> TIP: Before pulling Ethernet, open one sample .py, .cpp, .hs, .rs, .jl, .f90, .lean, .tex, .ts, .tsx, .glsl, .wgsl, and .glb file"
    echo "    in VS Code so lazy language servers finish any first-run binary downloads, then re-run:"
    echo "    tar -czf $CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz -C \$HOME/.vscode extensions"
  fi
fi

