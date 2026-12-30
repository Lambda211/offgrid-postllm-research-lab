#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# UNIFIED OFF-GRID POST-LLM & FORMAL MATH RESEARCH LAB PROVISIONER (v43 — Modular)
# Preserves the exact top-level CLI flags, storage profiles, GPU detection, and
# STAGE_*=0|1 toggles while delegating to:
#   - scripts/lib/common.sh     : CLI parser, storage/GPU setup, backup-first helpers
#   - scripts/stages/*.sh       : 26 modular, standalone-runnable stage scripts
#   - python/**/*.py            : Standalone MCP servers, harvesters, indexers & tools
#   - labs/                     : All 12 Mastery Labs (6 ML/DL + 6 Lean 4)
#
# Quickstart:
#   ./scripts/setup_offgrid_postllm_lab.sh [OPTIONS]
#   ./scripts/stages/14_kilo_unified_config.sh --non-interactive  # run any stage solo
# ==============================================================================

_ENTRY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$_ENTRY_DIR/lib/common.sh"

# Parse CLI flags, select storage profile, detect GPU backend, verify mounts & init paths
offgrid_init "$@"

# Execute all 26 stages in order (each honours its own STAGE_*=0|1 toggle)
source "$STAGES_DIR/01_system_and_cpp.sh"
source "$STAGES_DIR/02_gpu_check.sh"
source "$STAGES_DIR/03_anaconda_and_envs.sh"
source "$STAGES_DIR/04_local_conda_channel.sh"
source "$STAGES_DIR/05_python_uv_and_julia.sh"
source "$STAGES_DIR/05b_rust_full.sh"
source "$STAGES_DIR/06_haskell_full.sh"
source "$STAGES_DIR/07_js_ts_threejs.sh"
source "$STAGES_DIR/08_agents_and_repos.sh"
source "$STAGES_DIR/09_local_models.sh"
source "$STAGES_DIR/10_lean_solvers_and_workspace.sh"
source "$STAGES_DIR/11_lean_domain_vaults.sh"
source "$STAGES_DIR/12_lean_mcp_and_search.sh"
source "$STAGES_DIR/13_research_library.sh"
source "$STAGES_DIR/14_kilo_unified_config.sh"
source "$STAGES_DIR/15_offline_mirrors.sh"
source "$STAGES_DIR/16_knowledge_base.sh"
source "$STAGES_DIR/17_datasets.sh"
source "$STAGES_DIR/18_iclr_neurips_archive.sh"
source "$STAGES_DIR/19_repro_datasets.sh"
source "$STAGES_DIR/20_physics_math_archive.sh"
source "$STAGES_DIR/21_vision_3d_combinatorial.sh"
source "$STAGES_DIR/22_gamedev_ue5_blender.sh"
source "$STAGES_DIR/23_research_curriculum.sh"
source "$STAGES_DIR/24_scientific_books.sh"
source "$STAGES_DIR/25_scientific_journals.sh"

echo "=============================================================================="
echo ">>> Off-Grid Post-LLM & Formal Math Research Lab (v43 Modular) provisioning complete!"
echo ">>>   [Storage Profile] $STORAGE_PROFILE"
echo ">>>   [Active Root    ] $SSD_ROOT"
echo ">>>   [Data Tier      ] $DATA_ROOT (symlinked into $SSD_ROOT/{datasets,conferences,arxiv-domains,books,journals,knowledge,caches,archives})"
echo ">>>   [GPU Backend    ] $GPU_VENDOR (${GPU_COUNT}x $GPU_NAME | index: $PYTORCH_WHEEL_INDEX)"
echo ">>> Next step: Run $SSD_ROOT/scripts/seal-airgap-offline.sh for your 48-hour"
echo ">>> simulated air-gap verification before physically disconnecting Ethernet."
echo "=============================================================================="
