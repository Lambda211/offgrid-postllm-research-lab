#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 19: CURATED ICLR/NEURIPS LAB REPRODUCTION DATASETS ON 12 TB HDD (~200-250 GB)
#   Covers all 7 non-weight reproduction pillars:
#     1. Post-Transformer / Sequence Probing (MAD, Zoology/MQAR, RULER)
#     2. Formal Lean 4 & Reasoning Robustness (PutnamBench, GSM-Symbolic, ZebraLogic, HLE-Verified, MathArena)
#     3. Algorithmic & Graph Structure Learning (CLRS-30, LRGB, QM9, PCQM4Mv2)
#     4. Offline RL & Goal-Conditioned World Models (OGBench 1M suite, Meta-World+)
#     5. 2D/3D Geometry & Scenes for Three.js (Objaverse 2 .glb shards + metadata, InternScenes code)
#     6. Execution-Verified Code & Optimization (LiveCodeBench, SWE-smith py/cpp/rs/ts, GSO)
#     7. Scientific & Failure-Mode Evaluation (Artificial Hivemind, CheMixHub)
# ==============================================================================
if [[ "$STAGE_REPRO_DATASETS" -eq 1 ]]; then
  echo ">>> [Stage 19/20] Downloading ICLR/NeurIPS lab reproduction datasets strictly to 12 TB HDD..."
  # shellcheck disable=SC1091
  source "$SSD_ROOT/envs/ml-core/bin/activate"
  export HF_HUB_ENABLE_HF_TRANSFER=1
  export TMPDIR="$BULK_TMPDIR"

  REPRO_DIR="$DATASETS_DIR/11_repro_labs"

  # --- 19.1 Post-Transformer & Sequence Architecture Probing (<2 GB) ---
  cd "$REPRO_DIR/01_arch_probing"
  [[ -d mad-lab ]] || git clone --depth 1 https://github.com/athms/mad-lab.git || true
  [[ -d zoology ]] || git clone --depth 1 https://github.com/HazyResearch/zoology.git || true
  [[ -d RULER ]]   || git clone --depth 1 https://github.com/NVIDIA/RULER.git || true

  # --- 19.2 Formal Lean 4 & Non-Saturated Reasoning Robustness (~1.5 GB) ---
  cd "$REPRO_DIR/02_formal_reasoning"
  [[ -d PutnamBench ]]     || git clone --depth 1 https://github.com/trishullab/PutnamBench.git || true
  [[ -d ml-gsm-symbolic ]] || git clone --depth 1 https://github.com/apple/ml-gsm-symbolic.git || true
  hf download --repo-type dataset apple/GSM-Symbolic \
    --local-dir "$REPRO_DIR/02_formal_reasoning/GSM-Symbolic" || true
  hf download --repo-type dataset allenai/ZebraLogicBench \
    --local-dir "$REPRO_DIR/02_formal_reasoning/ZebraLogicBench" || true
  hf download --repo-type dataset skylenage-ai/HLE-Verified \
    --local-dir "$REPRO_DIR/02_formal_reasoning/HLE-Verified" || true
  hf download --repo-type dataset MathArena/aime_2026 \
    --local-dir "$REPRO_DIR/02_formal_reasoning/MathArena-aime_2026" || true
  # Optional gated benchmark (requires accepting license on HF & setting HF_TOKEN):
  if [[ -n "$HF_TOKEN" ]]; then
    hf download --repo-type dataset cais/hle \
      --local-dir "$REPRO_DIR/02_formal_reasoning/cais-hle" || true
  fi

  # --- 19.3 Algorithmic & Graph Structure Learning (~15 GB) ---
  cd "$REPRO_DIR/03_algo_graphs"
  [[ -d clrs ]] || git clone --depth 1 https://github.com/google-deepmind/clrs.git || true
  # Pre-download Long Range Graph Benchmark (LRGB) datasets onto 12 TB HDD via PyG
  python "$PYTHON_DIR/tools/download_repro_lrgb.py" "$REPRO_DIR/03_algo_graphs/LRGB" || true
  hf download --repo-type dataset liuganghuggingface/moldata-qm9 \
    --local-dir "$REPRO_DIR/03_algo_graphs/moldata-qm9" || true
  hf download --repo-type dataset liuganghuggingface/moldata-pcqm4mv2 \
    --local-dir "$REPRO_DIR/03_algo_graphs/moldata-pcqm4mv2" || true

  # --- 19.4 Offline RL, Goal-Conditioned World Models & Control (~35-45 GB) ---
  cd "$REPRO_DIR/04_rl_world_models"
  [[ -d ogbench ]]   || git clone --depth 1 https://github.com/seohongpark/ogbench.git || true
  [[ -d Metaworld ]] || git clone --depth 1 https://github.com/Farama-Foundation/Metaworld.git || true
  # Pre-download core 1M state + visual OGBench datasets onto 12 TB HDD (skips 1B shards)
  python "$PYTHON_DIR/tools/download_repro_ogbench.py" "$OGBENCH_DATA_DIR" || true

  # --- 19.5 2D/3D Geometry & Simulatable Scenes for Three.js (~107 GB for 2 Objaverse shards) ---
  cd "$REPRO_DIR/05_3d_geometry"
  [[ -d InternScenes ]] || git clone --depth 1 https://github.com/InternRobotics/InternScenes.git || true
  # Objaverse 1.0 full metadata (~0.6 GB) + selected native .glb shards (~53 GB/shard)
  hf download --repo-type dataset allenai/objaverse \
    --include "metadata/*" "object-paths.json.gz" "lvis-annotations.json.gz" \
    --local-dir "$REPRO_DIR/05_3d_geometry/objaverse" || true
  for shard in $OBJAVERSE_SHARDS; do
    echo "    Downloading Objaverse .glb shard: glbs/$shard (~53 GB)..."
    hf download --repo-type dataset allenai/objaverse \
      --include "glbs/${shard}/*" \
      --local-dir "$REPRO_DIR/05_3d_geometry/objaverse" || true
  done
  # Optional gated InternScenes layout JSONs (requires accepting license on HF + HF_TOKEN):
  if [[ -n "$HF_TOKEN" ]]; then
    hf download --repo-type dataset InternRobotics/InternScenes \
      --include "*Layout_info*" \
      --local-dir "$REPRO_DIR/05_3d_geometry/InternScenes-layouts" || true
  fi

  # --- 19.6 Execution-Verified Code & Systems Optimization (~8 GB) ---
  cd "$REPRO_DIR/06_code_systems"
  [[ -d LiveCodeBench ]] || git clone --depth 1 https://github.com/LiveCodeBench/LiveCodeBench.git || true
  [[ -d gso ]]           || git clone --depth 1 https://github.com/gso-bench/gso.git || true
  hf download --repo-type dataset livecodebench/code_generation_lite \
    --local-dir "$REPRO_DIR/06_code_systems/LiveCodeBench-lite" || true
  hf download --repo-type dataset gso-bench/gso \
    --local-dir "$REPRO_DIR/06_code_systems/gso" || true
  # Active language-specific SWE-smith splits matching your Python, C++, Rust & TypeScript stack
  for lang in py cpp rs ts; do
    hf download --repo-type dataset "SWE-bench/SWE-smith-${lang}" \
      --local-dir "$REPRO_DIR/06_code_systems/SWE-smith-${lang}" || true
  done

  # --- 19.7 Scientific & Failure-Mode Evaluation (~3 GB) ---
  cd "$REPRO_DIR/07_science_failure_modes"
  [[ -d artificial-hiveminds ]] || git clone --depth 1 https://github.com/liweijiang/artificial-hiveminds.git || true
  [[ -d chemixhub ]]            || git clone --depth 1 https://github.com/chemcognition-lab/chemixhub.git || true
  for ah_ds in infinite-chats-taxonomy infinite-chats-eval infinite-chats-human-absolute infinite-chats-human-pairwise; do
    hf download --repo-type dataset "liweijiang/${ah_ds}" \
      --local-dir "$REPRO_DIR/07_science_failure_modes/${ah_ds}" || true
  done
  hf download --repo-type dataset liuganghuggingface/moldata-chemixhub \
    --local-dir "$REPRO_DIR/07_science_failure_modes/moldata-chemixhub" || true

  # --- 19.8 Materials Science & Inverse / Topology Optimization Design Datasets (~12-15 GB) ---
  cd "$REPRO_DIR/08_materials_design"
  # LeMat-Bulk: 6.7M inorganic bulk crystal structures / 5.9M materials in compact Parquet (3.76 GB)
  hf download --repo-type dataset LeMaterial/LeMat-Bulk \
    --local-dir "$REPRO_DIR/08_materials_design/LeMat-Bulk" || true
  # Materials Project Trajectories (MPtrj) in AtomPack format (~3-5 GB) for MLIP & relaxation benchmarks
  hf download --repo-type dataset LeMaterial/Atompack \
    --include "mptrj/*" "README.md" "_conversion_summary.json" \
    --local-dir "$REPRO_DIR/08_materials_design/Atompack-mptrj" || true
  # Optional: Uncomment below to add full LeMaterial/Atompack (~574 GB incl. OMat24, OC20/22, sAlex):
  # hf download --repo-type dataset LeMaterial/Atompack \
  #   --local-dir "$REPRO_DIR/08_materials_design/Atompack-full" || true

  deactivate
fi

