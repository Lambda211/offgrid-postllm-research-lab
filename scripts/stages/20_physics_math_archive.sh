#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 20: 15-YEAR 36-CATEGORY ARXIV VAULT (C*-ALGEBRAS/OA, OPERADS/RA/RT, TQFT, AQFT, MEASURE/MG, SPECTRAL, TOPOS, MODEL THEORY, TOPO, NT, SP, PROB/STATS, MATERIALS, ANALYSIS, QFT/QM, AG, HoTT, GEO, OPT & LOGIC)
#   Stored strictly on 12 TB HDD ($ARXIV_DOMAINS_DIR -> /mnt/lab-hdd/lab-data/arxiv_domains)
#   Vector index stored in loopback Qdrant ($QDRANT_URL, INT8 quantized on 2 TB SSD)
#
#   Includes EVERYTHING:
#     1. Living Encyclopedias & Lurie Canonical Monographs (Stacks Project, nLab, Kerodon, HA, HTT, SAG)
#     2. Formal HoTT & Univalent Proof Libraries (HoTT Book, Cubical Agda, 1Lab, agda-unimath,
#        TypeTopology, Coq-HoTT, UniMath) + Agda / SageMath (computational AG)
#     3. Complete 15-year (2012-2026) arXiv manifest across 12 categories:
#        hep-th, quant-ph, math-ph, math.AG, math.AT, math.CT, math.KT, math.LO, cs.LO,
#        hep-lat, math.QA, math.SG (~308K-357K+ unique primary papers)
#     4. Lossless stripped LaTeX Parquet (~20-36 GB) filtered from scholarweave/arxiv-latex
#     5. ALL ~330K+ Camera-Ready PDFs (~400-700 GB) via GCS public arxiv-dataset (resumable)
#     6. Loopback Qdrant INT8 Quantized Semantic Index (~20-35 GB on SSD)
# ==============================================================================
if [[ "$STAGE_PHYSICS_MATH_ARCHIVE" -eq 1 ]]; then
  echo ">>> [Stage 20/20] Building 15-year QFT/QM, Algebraic Geometry & Homotopy/HoTT vault -> 12 TB HDD..."
  load_conda

  # 20A. Living Encyclopedias, Jacob Lurie Monographs & Formal HoTT Libraries (~10-20 GB)
  if [[ "$STAGE_20A_REPOS" -eq 1 ]]; then
  echo "    [20A] Cloning Stacks Project, nLab, Lurie Monographs & Formal HoTT proof libraries..."
  cd "$ARXIV_DOMAINS_DIR/living_libraries/encyclopedias"
  [[ -d stacks-project ]] || git clone --depth 1 https://github.com/stacks/stacks-project.git || true
  [[ -d nlab-content ]]   || git clone --depth 1 https://github.com/ncatlab/nlab-content.git || true

  cd "$ARXIV_DOMAINS_DIR/living_libraries/lurie_texts"
  aria2c -c -x 4 -s 4 -o kerodon.pdf "https://kerodon.net/kerodon.pdf" || true
  aria2c -c -x 4 -s 4 -o HTT.pdf "https://www.math.ias.edu/~lurie/papers/HTT.pdf" || true
  aria2c -c -x 4 -s 4 -o HA.pdf "https://www.math.ias.edu/~lurie/papers/HA.pdf" || true
  aria2c -c -x 4 -s 4 -o SAG.pdf "https://www.math.ias.edu/~lurie/papers/SAG-rootfile.pdf" || true

  cd "$ARXIV_DOMAINS_DIR/living_libraries/hott_formalizations"
  HOTT_REPOS=(
    "https://github.com/HoTT/book.git"
    "https://github.com/agda/cubical.git"
    "https://github.com/the1lab/1lab.git"
    "https://github.com/UniMath/agda-unimath.git"
    "https://github.com/martinescardo/TypeTopology.git"
    "https://github.com/HoTT/Coq-HoTT.git"
    "https://github.com/UniMath/UniMath.git"
  )
  for url in "${HOTT_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 "$url" "$name" || echo "    [WARN] Failed to clone $url"
  done

  # 20A-2. Curated Differential/Information/Symplectic/Complex Geometry, Hamiltonian,
  #        Stochastic Optimization & Automated Logic Experiment Repositories
  echo "    [20A-2] Cloning Differential/Info/Symplectic/Complex Geometry, Hamiltonian, Stochastic Opt & Logic repos..."
  cd "$ARXIV_DOMAINS_DIR/living_libraries/geometry_opt_logic_repos"
  GEO_OPT_LOGIC_REPOS=(
    # Differential Geometry, Riemannian Optimization & Information Geometry
    "https://github.com/geomstats/geomstats.git"
    "https://github.com/pymanopt/pymanopt.git"
    "https://github.com/geoopt/geoopt.git"
    "https://github.com/PythonOT/POT.git"
    "https://github.com/ott-jax/ott.git"
    # Symplectic Geometry & Hamiltonian Mechanics (Neural + Structure-Preserving Integrators)
    "https://github.com/greydanus/hamiltonian-nn.git"
    "https://github.com/bentaps/strupnet.git"
    "https://github.com/JuliaGNI/GeometricIntegrators.jl.git"
    # Optimization & Stochastic Optimization Benchmarks / Second-Order & Spectral Optimizers
    "https://github.com/mlcommons/algorithmic-efficiency.git"
    "https://github.com/KellerJordan/Muon.git"
    "https://github.com/nikhilvyas/SOAP.git"
    "https://github.com/haydn-jones/SOAP_JAX.git"
    "https://github.com/google-deepmind/kfac-jax.git"
    # Complex Geometry & Calabi-Yau Numerical Metrics
    "https://github.com/Justin-Tan/cymyc.git"
    "https://github.com/LiamMcAllisterGroup/cytools.git"
    # Logic, First-Order ATP, SAT & Answer Set / Epistemic Logic Programming
    "https://github.com/vprover/vampire.git"
    "https://github.com/potassco/clingo.git"
    "https://github.com/potassco/eclingo.git"
    "https://github.com/pysathq/pysat.git"
  )
  for url in "${GEO_OPT_LOGIC_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 "$url" "$name" || echo "    [WARN] Failed to clone $url"
  done

  # 20A-3. Curated Materials Science, Inverse/Topology Optimization Design &
  #        Real/Functional/Numerical/Harmonic/Semiclassical Analysis Repositories
  echo "    [20A-3] Cloning Materials Science, Inverse/Topology Design & Analysis repos..."
  cd "$ARXIV_DOMAINS_DIR/living_libraries/materials_analysis_repos"
  MAT_ANAL_REPOS=(
    # Materials Science, Crystal Discovery & Inverse Materials Design
    "https://github.com/microsoft/mattergen.git"
    "https://github.com/janosh/matbench-discovery.git"
    "https://github.com/ACEsuit/mace.git"
    "https://github.com/FAIR-Chem/fairchem.git"
    "https://github.com/materialsproject/pymatgen.git"
    # Topology Optimization, Differentiable FEM & Photonic/Metamaterial Inverse Design
    "https://github.com/deepmodeling/jax-fem.git"
    "https://github.com/invrs-io/gym.git"
    "https://github.com/invrs-io/opt.git"
    "https://github.com/invrs-io/fmmax.git"
    "https://github.com/dl4to/dl4to.git"
    # Numerical, Spectral, Functional & Harmonic Analysis
    "https://github.com/FEniCS/dolfinx.git"
    "https://github.com/DedalusProject/dedalus.git"
    "https://github.com/kymatio/kymatio.git"
    "https://github.com/chebpy/chebpy.git"
    "https://github.com/flatironinstitute/finufft.git"
  )
  for url in "${MAT_ANAL_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 "$url" "$name" || echo "    [WARN] Failed to clone $url"
  done

  # 20A-4. Curated Topology, Quantum Topology, Number Theory (incl. Lean 4 FLT),
  #        Signal Processing, Probability, Statistics & Stochastic Process Repositories
  echo "    [20A-4] Cloning Topology, Quantum Topology, Number Theory, Signal Processing & Prob/Stats/Stochastic repos..."
  cd "$ARXIV_DOMAINS_DIR/living_libraries/topo_nt_sp_prob_repos"
  TOPO_NT_SP_PROB_REPOS=(
    # Topology, Quantum Topology, 3-Manifolds & Algebraic/Persistent Topology (TDA)
    "https://github.com/3-manifolds/SnapPy.git"
    "https://github.com/regina-normal/regina.git"
    "https://github.com/GUDHI/gudhi-devel.git"
    "https://github.com/scikit-tda/ripser.py.git"
    # Number Theory (High-Speed C/FLINT + Lean 4 Fermat's Last Theorem Formalizations!)
    "https://github.com/flintlib/flint.git"
    "https://github.com/ImperialCollegeLondon/FLT.git"
    "https://github.com/anthropics/fermats-last-theorem.git"
    # Signal Processing (Differentiable PHY/Comms, Graph SP, Wavelet Synchrosqueezing, Audio)
    "https://github.com/NVlabs/sionna.git"
    "https://github.com/epfl-lts2/pygsp.git"
    "https://github.com/OverLordGoldDragon/ssqueezepy.git"
    "https://github.com/librosa/librosa.git"
    # Probability, Bayesian Statistics, Conformal Prediction & Stochastic Processes / Rough Paths
    "https://github.com/pyro-ppl/numpyro.git"
    "https://github.com/blackjax-devs/blackjax.git"
    "https://github.com/google-research/torchsde.git"
    "https://github.com/patrick-kidger/diffrax.git"
    "https://github.com/scikit-learn-contrib/MAPIE.git"
  )
  for url in "${TOPO_NT_SP_PROB_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 "$url" "$name" || echo "    [WARN] Failed to clone $url"
  done

  # 20A-5. Curated C*-Algebras, AQFT, TQFT, Operads, Topos Theory & Model Theory Repositories
  echo "    [20A-5] Cloning C*-Algebras/AQFT, TQFT/Tensor Categories, Operads, Topos & Model Theory repos..."
  cd "$ARXIV_DOMAINS_DIR/living_libraries/oa_operads_tqft_topos_repos"
  OA_OPERADS_TQFT_TOPOS_REPOS=(
    # Operator Algebras, C*-Algebras, Spectral Theory & AQFT (Lean 4 + Python)
    "https://github.com/hilbert6/hilbert6.git"
    "https://github.com/jcmgray/quimb.git"
    # TQFT, Fusion / Modular Tensor Categories, String Diagrams & Operads
    "https://github.com/discopy/discopy.git"
    "https://github.com/zxcalc/pyzx.git"
    "https://github.com/AlgebraicJulia/Catlab.jl.git"
    "https://github.com/hmoeneclaey/operads.git"
    # Topos Theory & Model Theory (Lean 4 Formalizations complementing Mathlib4)
    "https://github.com/CharredLee/topos.git"
    "https://github.com/cameronfreer/infinitary-logic.git"
    "https://github.com/cameronfreer/computable-model-theory.git"
  )
  for url in "${OA_OPERADS_TQFT_TOPOS_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 "$url" "$name" || echo "    [WARN] Failed to clone $url"
  done

  else
    echo "    [Stage 20A] Skipped (STAGE_20A_REPOS=0)"
  fi

  # 20B. Optional Computational AG (SageMath) & Agda/Cadabra2 Tooling
  if [[ "$STAGE_20B_TOOLS" -eq 1 ]]; then
  if [[ "$ARXIV_INSTALL_SAGEMATH" -eq 1 ]]; then
    if ! conda env list | grep -q "^lab-sagemath "; then
      if ! restore_conda_env_from_pack "lab-sagemath"; then
        if [[ "$OFFLINE_ONLY" -ne 1 ]]; then
          echo "    [20B] Creating dedicated SageMath Conda environment (computational Algebraic Geometry)..."
          conda create -y -n lab-sagemath -c conda-forge sage python=3.12 || \
            echo "    [WARN] SageMath conda install skipped — inspect conda-forge solver if needed."
        fi
      fi
    fi
  fi
  # Best-effort Agda, Cadabra2, E-Prover & Macaulay2 install via APT (Cubical HoTT, QFT, First-Order ATP, Complex/Algebraic Geometry)
  for extra_pkg in agda cadabra2 eprover macaulay2 regina-normal pari-gp; do
    sudo apt-get install -y "$extra_pkg" 2>/dev/null || echo "    [INFO] Optional apt package skipped: $extra_pkg"
  done

  else
    echo "    [Stage 20B] Skipped (STAGE_20B_TOOLS=0)"
  fi

  # 20C. Fetch secemp9/arxiv-complete Metadata Parquet (~4.35 GB) onto 12 TB HDD
  if [[ "$STAGE_20C_METADATA" -eq 1 ]]; then
    echo "    [Stage 20C] Fetching arXiv complete metadata index (4.35 GB) onto 12 TB HDD..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp env HF_HUB_ENABLE_HF_TRANSFER=1 TMPDIR="$BULK_TMPDIR" \
      hf download --repo-type dataset secemp9/arxiv-complete \
        --include "metadata/*" \
        --local-dir "$ARXIV_DOMAINS_DIR/metadata/secemp9-arxiv-complete" || true
  else
    echo "    [Stage 20C] Metadata download skipped (STAGE_20C_METADATA=0)"
  fi

  # 20D. Write Resumable Full-History (1991-2026) arXiv Domain Harvester (Modern + Old-Style IDs + Legacy Aliases)
  install_python_asset "harvesters/harvest_arxiv_domains.py" "$LIB_ROOT/harvest_arxiv_domains.py"

  # 20E. Write Compartmentalized, Checkpointed, Dual-GPU BF16 gRPC Qdrant Indexer for the 15-Year arXiv Vault
  install_python_asset "indexers/index_arxiv_domains.py" "$LIB_ROOT/index_arxiv_domains.py"

  # Run compartmentalized Stage 20 sub-phases (all resumable via SQLite WAL checkpoints)
  if [[ "$STAGE_20C_METADATA" -eq 1 ]]; then
    echo "    [Stage 20C] Building/updating 15-year arXiv SQLite manifest..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_arxiv_domains.py" --manifest \
      | tee -a "$LIB_ROOT/logs/harvest_arxiv_manifest.log"
  fi

  if [[ "$STAGE_20D_HARVEST_FILES" -eq 1 ]]; then
    ARXIV_FILE_FLAGS=""
    [[ "$ARXIV_FETCH_LATEX" -eq 1 ]] && ARXIV_FILE_FLAGS="$ARXIV_FILE_FLAGS --latex"
    [[ "$ARXIV_FETCH_PDFS" -eq 1 ]] && ARXIV_FILE_FLAGS="$ARXIV_FILE_FLAGS --pdfs"
    [[ "$ARXIV_FETCH_SRC_TARS" -eq 1 ]] && ARXIV_FILE_FLAGS="$ARXIV_FILE_FLAGS --src"
    if [[ -n "$ARXIV_FILE_FLAGS" ]]; then
      echo "    [Stage 20D] Harvesting LaTeX Parquet shards & GCS PDFs (resumable): $ARXIV_FILE_FLAGS"
      # shellcheck disable=SC2086
      PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_arxiv_domains.py" $ARXIV_FILE_FLAGS \
        | tee -a "$LIB_ROOT/logs/harvest_arxiv_files.log"
    fi
  else
    echo "    [Stage 20D] Skipped (STAGE_20D_HARVEST_FILES=0)"
  fi

  if [[ "$STAGE_20E_INDEX_ARXIV" -eq 1 ]]; then
    ensure_qdrant_running
    GPU_CNT="$(conda run -n lab-library-mcp python -c 'import torch; print(torch.cuda.device_count())' 2>/dev/null || echo 1)"
    if [[ "$GPU_CNT" -ge 2 ]]; then
      echo "    [Stage 20E] Indexing 15-year arXiv vault across BOTH R9700 GPUs in parallel (BF16, gRPC, deferred HNSW, checkpointed)..."
      PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=0" conda run --no-capture-output -n lab-library-mcp \
        python -u "$LIB_ROOT/index_arxiv_domains.py" --shard 0/2 \
        2>&1 | tee -a "$LIB_ROOT/logs/index_arxiv_gpu0.log" &
      ARXIV_PID0=$!
      PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=1" conda run --no-capture-output -n lab-library-mcp \
        python -u "$LIB_ROOT/index_arxiv_domains.py" --shard 1/2 \
        2>&1 | tee -a "$LIB_ROOT/logs/index_arxiv_gpu1.log" &
      ARXIV_PID1=$!
      wait "$ARXIV_PID0" || true
      wait "$ARXIV_PID1" || true
    else
      echo "    [Stage 20E] Indexing 15-year arXiv vault on single GPU (BF16, gRPC, deferred HNSW, checkpointed)..."
      PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_arxiv_domains.py" \
        2>&1 | tee -a "$LIB_ROOT/logs/index_arxiv_gpu0.log" || true
    fi
    # Restore HNSW indexing_threshold=20000 after bulk upload completes
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_arxiv_domains.py" --finalize-hnsw || true
  else
    echo "    [Stage 20E] Skipped (STAGE_20E_INDEX_ARXIV=0)"
  fi

  if [[ "$STAGE_20F_REFRESH_LEAN" -eq 1 ]]; then
    ensure_qdrant_running
    echo "    [Stage 20F] Incrementally indexing newly cloned Stage 20 Lean repos (skips already-checkpointed files)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_lean_vault.py" \
      --scope non-tauceti | tee -a "$LIB_ROOT/logs/index_lean_vault.log" || true
  else
    echo "    [Stage 20F] Skipped (STAGE_20F_REFRESH_LEAN=0)"
  fi
fi
