#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 17: MULTI-PARADIGM DATASETS STRICTLY ON 12 TB HDD (~2.83 TB TOTAL)
# ==============================================================================
if [[ "$STAGE_DATASETS" -eq 1 ]]; then
  echo ">>> [Stage 17/20] Downloading multi-paradigm datasets strictly to 12 TB HDD ($DATASETS_DIR)..."
  # shellcheck disable=SC1091
  source "$SSD_ROOT/envs/ml-core/bin/activate"
  export HF_HUB_ENABLE_HF_TRANSFER=1
  export TMPDIR="$BULK_TMPDIR"

  # 1. Rapid Prototyping (~30 GB)
  hf download --repo-type dataset roneneldan/TinyStories \
    --local-dir "$DATASETS_DIR/01_proto/TinyStories"
  hf download --repo-type dataset HuggingFaceFW/fineweb-edu \
    --include "sample/10BT/*" \
    --local-dir "$DATASETS_DIR/01_proto/fineweb-edu-10BT"

  # 2. Scaled Pretraining Text (~1.09 TB)
  hf download --repo-type dataset HuggingFaceFW/fineweb-edu \
    --include "sample/350BT/*" \
    --local-dir "$DATASETS_DIR/02_text/fineweb-edu-350BT"
  hf download --repo-type dataset HuggingFaceTB/cosmopedia \
    --local-dir "$DATASETS_DIR/02_text/cosmopedia"

  # 3. Math & Informal Proof Corpora (~97 GB)
  hf download --repo-type dataset HuggingFaceTB/finemath \
    --include "finemath-4plus/*" \
    --local-dir "$DATASETS_DIR/03_math_formal/finemath-4plus"
  hf download --repo-type dataset open-web-math/open-web-math \
    --local-dir "$DATASETS_DIR/03_math_formal/open-web-math"
  hf download --repo-type dataset EleutherAI/proof-pile-2 \
    --local-dir "$DATASETS_DIR/03_math_formal/proof-pile-2"

  # 3B. Lean 4 Formal Theorem-Proving Datasets (~5 GB)
  hf download --repo-type dataset internlm/Lean-Workbook \
    --local-dir "$DATASETS_DIR/03b_lean_formal/Lean-Workbook"
  hf download --repo-type dataset Goedel-LM/Lean-workbook-proofs \
    --local-dir "$DATASETS_DIR/03b_lean_formal/Lean-workbook-proofs"
  hf download --repo-type dataset internlm/Lean-Github \
    --local-dir "$DATASETS_DIR/03b_lean_formal/Lean-Github"
  hf download --repo-type dataset amitayusht/clever \
    --local-dir "$DATASETS_DIR/03b_lean_formal/clever"

  # 4. Reasoning, Fluid Intelligence & Benchmarks (~4 GB)
  cd "$DATASETS_DIR/04_reasoning"
  [[ -d ARC-AGI ]]   || git clone https://github.com/fchollet/ARC-AGI.git
  [[ -d ARC-AGI-2 ]] || git clone https://github.com/arcprize/ARC-AGI-2.git || true
  hf download --repo-type dataset open-thoughts/OpenThoughts-114k \
    --local-dir "$DATASETS_DIR/04_reasoning/OpenThoughts-114k"
  hf download --repo-type dataset princeton-nlp/SWE-bench_Verified \
    --local-dir "$DATASETS_DIR/04_reasoning/SWE-bench_Verified"
  hf download --repo-type dataset RMT-team/babilong \
    --local-dir "$DATASETS_DIR/04_reasoning/babilong"

  # 4B. LRM & RLVR Reproduction Datasets (~67 GB)
  hf download --repo-type dataset nvidia/OpenMathReasoning \
    --local-dir "$DATASETS_DIR/04b_lrm_rlvr/OpenMathReasoning"
  hf download --repo-type dataset nvidia/OpenCodeReasoning \
    --local-dir "$DATASETS_DIR/04b_lrm_rlvr/OpenCodeReasoning"
  hf download --repo-type dataset BytedTsinghua-SIA/DAPO-Math-17k \
    --local-dir "$DATASETS_DIR/04b_lrm_rlvr/DAPO-Math-17k"
  hf download --repo-type dataset open-r1/OpenR1-Math-220k \
    --local-dir "$DATASETS_DIR/04b_lrm_rlvr/OpenR1-Math-220k"
  hf download --repo-type dataset simplescaling/s1K \
    --local-dir "$DATASETS_DIR/04b_lrm_rlvr/s1K"
  hf download --repo-type dataset GAIR/LIMO \
    --local-dir "$DATASETS_DIR/04b_lrm_rlvr/LIMO"
  hf download --repo-type dataset SynthLabsAI/Big-Math-RL-Verified \
    --local-dir "$DATASETS_DIR/04b_lrm_rlvr/Big-Math-RL-Verified"

  # 5. Code & Algorithmic Systems (~2 GB + optional gated Stack v2)
  hf download --repo-type dataset bigcode/commitpackft \
    --local-dir "$DATASETS_DIR/05_code/commitpackft"
  # Uncomment below after accepting license & setting HF_TOKEN for The Stack v2 (~1.5 TB):
  # hf download --repo-type dataset bigcode/the-stack-v2-dedup \
  #   --include "data/Python/*" "data/C++/*" "data/Rust/*" "data/C/*" "data/Haskell/*" "data/Lean/*" \
  #   --local-dir "$DATASETS_DIR/05_code/the-stack-v2-core"

  # 6. Diverse Physics PDEs from The Well (~585 GB total; leak-free shear_flow v2.0)
  hf download --repo-type dataset polymathic-ai/turbulent_radiative_layer_2D \
    --local-dir "$DATASETS_DIR/08_science_graphs/the_well/turbulent_radiative_layer_2D" || true
  hf download --repo-type dataset polymathic-ai/gray_scott_reaction_diffusion \
    --local-dir "$DATASETS_DIR/08_science_graphs/the_well/gray_scott_reaction_diffusion" || true
  hf download --repo-type dataset polymathic-ai/active_matter \
    --local-dir "$DATASETS_DIR/08_science_graphs/the_well/active_matter" || true
  hf download --repo-type dataset polymathic-ai/MHD_64 \
    --local-dir "$DATASETS_DIR/08_science_graphs/the_well/MHD_64" || true
  hf download --repo-type dataset polymathic-ai/planetswe \
    --local-dir "$DATASETS_DIR/08_science_graphs/the_well/planetswe" || true
  the-well-download \
    --base-path "$DATASETS_DIR/08_science_graphs/the_well" \
    --dataset shear_flow || true

  # 7. Compact World Models, Robotics & Continuous Time-Series (~945 GB total)
  hf download --repo-type dataset Salesforce/GiftEval \
    --local-dir "$DATASETS_DIR/10_timeseries_robotics/GiftEval"
  hf download --repo-type dataset lerobot/libero \
    --local-dir "$DATASETS_DIR/10_timeseries_robotics/lerobot-libero"
  hf download --repo-type dataset lerobot/metaworld_mt50 \
    --local-dir "$DATASETS_DIR/10_timeseries_robotics/lerobot-metaworld-mt50"
  hf download --repo-type dataset autogluon/chronos_datasets \
    --local-dir "$DATASETS_DIR/10_timeseries_robotics/chronos_datasets"

  # 8. Alignment & Instruction (~3 GB)
  hf download --repo-type dataset HuggingFaceH4/ultrafeedback_binarized \
    --local-dir "$DATASETS_DIR/09_audio_align/ultrafeedback"
  hf download --repo-type dataset teknium/OpenHermes-2.5 \
    --local-dir "$DATASETS_DIR/09_audio_align/OpenHermes-2.5"

  deactivate
fi

