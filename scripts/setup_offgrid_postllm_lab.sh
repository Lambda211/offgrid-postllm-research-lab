#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# UNIFIED OFF-GRID POST-LLM & FORMAL MATH RESEARCH LAB PROVISIONER (v39 — Open-Source Release)
# Target: Ubuntu 24.04/26.04 LTS | Auto-Detected AMD ROCm (Default: 2x Radeon AI PRO R9700 / gfx1201)
#         OR NVIDIA CUDA GPUs | Dual-Drive (2 TB SSD + 12 TB HDD, Default) OR Single-Disk Profile
#
# Quickstart:
#   chmod +x setup_offgrid_postllm_lab.sh
#   ./setup_offgrid_postllm_lab.sh
#
# CLI Flags (optional — bypasses interactive prompts for automation/tmux):
#   --profile dual-drive|single-disk   Storage profile (default: prompted; dual-drive if non-interactive)
#   --gpu auto|amd|nvidia|cpu          GPU backend (default: auto; falls back to AMD R9700 / gfx1201)
#   --single-root /path/to/lab         Root folder when using --profile single-disk (default: /srv/lab)
#   --hdd-mount /mnt/lab-hdd           Secondary HDD mount point for dual-drive profile
#   --non-interactive | -y             Accept defaults without prompting
#   -h | --help                        Show usage and exit
#
# Storage Profiles:
#   [1] dual-drive (DEFAULT — Author's Reference Setup):
#       - Fast Boot SSD (/srv/lab)          : OS, toolchains, hot GGUFs, Qdrant RAG, workspace
#       - Secondary Bulk HDD (/mnt/lab-hdd) : Datasets, archives, MIT OCW, books, caches
#   [2] single-disk (All-in-One Sole Disk):
#       - Unified Root ($SSD_ROOT, default /srv/lab) + $SSD_ROOT/lab-data
#       - Identical symlink topology (/srv/lab/{datasets,conferences,arxiv-domains,books,...})
# ==============================================================================

# --- Parse Optional CLI Arguments ---
_CLI_PROFILE="${STORAGE_PROFILE:-}"
_CLI_GPU_VENDOR="${GPU_VENDOR:-}"
_CLI_HDD_MOUNT="${HDD_MOUNT:-}"
_CLI_DATA_ROOT="${DATA_ROOT:-}"
_CLI_SINGLE_ROOT="${SINGLE_DISK_ROOT:-}"
NON_INTERACTIVE="${NON_INTERACTIVE:-0}"

show_usage() {
  cat << 'USAGE_EOF'
Usage: ./setup_offgrid_postllm_lab.sh [OPTIONS]

Options:
  --profile <dual-drive|single-disk>  Select storage layout (default: interactive prompt; dual-drive)
  --gpu <auto|amd|nvidia|cpu>         Select GPU backend (default: auto; fallback: AMD Radeon AI PRO R9700)
  --single-root <DIR>                 Base directory for single-disk profile (default: /srv/lab)
  --hdd-mount <DIR>                   Secondary HDD mount for dual-drive profile (default: /mnt/lab-hdd)
  --non-interactive, -y               Skip interactive storage profile prompt (use default dual-drive)
  -h, --help                          Print this help message and exit

Environment overrides:
  STORAGE_PROFILE=dual-drive|single-disk
  GPU_VENDOR=auto|amd|nvidia|cpu
  AMD_GFX_TARGET=gfx1201              (auto-detected via rocminfo; default: gfx1201)
  PYTORCH_WHEEL_INDEX=<url>           (auto-selected: rocm7.2 for AMD, cu128 for NVIDIA)
  STAGE_*=0|1                         (enable/disable any of the 24 compartmentalized stages)
USAGE_EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile)
      _CLI_PROFILE="${2:?Missing value for --profile (dual-drive|single-disk)}"
      shift 2
      ;;
    --gpu)
      _CLI_GPU_VENDOR="${2:?Missing value for --gpu (auto|amd|nvidia|cpu)}"
      shift 2
      ;;
    --single-root)
      _CLI_SINGLE_ROOT="${2:?Missing value for --single-root}"
      shift 2
      ;;
    --hdd-mount)
      _CLI_HDD_MOUNT="${2:?Missing value for --hdd-mount}"
      shift 2
      ;;
    --non-interactive|-y)
      NON_INTERACTIVE=1
      shift
      ;;
    -h|--help)
      show_usage
      exit 0
      ;;
    *)
      echo "!!! Unknown argument: $1 (run with --help for usage)"
      exit 1
      ;;
  esac
done

# ==============================================================================
# PRIOR STEP 1: STORAGE PROFILE SELECTION (DUAL-DRIVE DEFAULT vs SINGLE-DISK)
# ==============================================================================
select_storage_profile() {
  local chosen="${_CLI_PROFILE}"

  if [[ -z "$chosen" ]]; then
    if [[ -t 0 && "$NON_INTERACTIVE" -ne 1 ]]; then
      echo "=============================================================================="
      echo ">>> PRIOR STEP: SELECT STORAGE MANAGEMENT PROFILE"
      echo "=============================================================================="
      echo "  [1] Dual-Drive Tiered (DEFAULT — 2 TB Boot SSD + 12 TB Secondary HDD)"
      echo "      * Fast SSD (/srv/lab)          : Toolchains, active envs, hot GGUFs, Qdrant, workspace"
      echo "      * Bulk HDD (/mnt/lab-hdd)      : Datasets, arXiv, ICLR/NeurIPS, MIT OCW, books, caches"
      echo "  [2] Single-Disk Unified (All-in-One Sole Disk)"
      echo "      * Single disk under one root   : Toolchains + lab-data on the same filesystem"
      echo "        (No separate HDD mount required; identical symlink paths for all scripts & labs)"
      echo ""
      local reply=""
      read -r -p "Select storage profile [1/2] (default: 1): " reply || reply="1"
      case "${reply:-1}" in
        1|dual|dual-drive|ssd+hdd)
          chosen="dual-drive"
          ;;
        2|single|single-disk|sole)
          chosen="single-disk"
          if [[ -z "$_CLI_SINGLE_ROOT" ]]; then
            local default_root="${SSD_ROOT:-/srv/lab}"
            local root_reply=""
            read -r -p "Single-disk root directory (default: $default_root): " root_reply || root_reply=""
            _CLI_SINGLE_ROOT="${root_reply:-$default_root}"
          fi
          ;;
        *)
          echo "!!! Invalid selection '$reply'. Expected 1 (dual-drive) or 2 (single-disk)."
          exit 1
          ;;
      esac
    else
      chosen="dual-drive"
    fi
  fi

  case "$chosen" in
    1|dual|dual-drive)
      export STORAGE_PROFILE="dual-drive"
      ;;
    2|single|single-disk)
      export STORAGE_PROFILE="single-disk"
      ;;
    *)
      echo "!!! Invalid STORAGE_PROFILE='$chosen'. Must be 'dual-drive' or 'single-disk'."
      exit 1
      ;;
  esac
}

select_storage_profile

# Configure storage roots according to the selected profile
if [[ "$STORAGE_PROFILE" == "single-disk" ]]; then
  export SSD_ROOT="${_CLI_SINGLE_ROOT:-${SSD_ROOT:-/srv/lab}}"
  export LAB_ROOT="$SSD_ROOT"
  export HDD_MOUNT="$SSD_ROOT"
  export DATA_ROOT="${_CLI_DATA_ROOT:-$SSD_ROOT/lab-data}"
  export ALLOW_SAME_FILESYSTEM=1
else
  # Dual-Drive Default: auto-load mount config written by setup_12tb_hdd-v2.sh (unless overridden on CLI)
  _DEFAULT_HDD_CONF="${_CLI_HDD_MOUNT:-/mnt/lab-hdd}/lab-data/.hdd-storage.conf"
  if [[ -f "$_DEFAULT_HDD_CONF" ]]; then
    # shellcheck disable=SC1090
    source "$_DEFAULT_HDD_CONF"
  elif [[ -f /etc/offgrid-lab-storage.conf ]]; then
    # shellcheck disable=SC1091
    source /etc/offgrid-lab-storage.conf
  fi
  [[ -n "$_CLI_HDD_MOUNT" ]] && HDD_MOUNT="$_CLI_HDD_MOUNT"
  [[ -n "$_CLI_DATA_ROOT" ]] && DATA_ROOT="$_CLI_DATA_ROOT"

  export SSD_ROOT="${SSD_ROOT:-/srv/lab}"
  export LAB_ROOT="$SSD_ROOT"
  export HDD_MOUNT="${HDD_MOUNT:-/mnt/lab-hdd}"
  export DATA_ROOT="${DATA_ROOT:-$HDD_MOUNT/lab-data}"
  export ALLOW_SAME_FILESYSTEM="${ALLOW_SAME_FILESYSTEM:-0}"
fi

export MODELS_ON_HDD="${MODELS_ON_HDD:-0}"
export PROFILE_B_N_CPU_MOE="${PROFILE_B_N_CPU_MOE:-8}"   # Profile B (UD-Q8_K_XL + Vision): routed MoE layers spilled to RAM

# ==============================================================================
# PRIOR STEP 2: GPU HARDWARE AUTO-DETECTION (AMD ROCm DEFAULT vs NVIDIA CUDA)
#   - Auto-detects NVIDIA (CUDA) vs AMD (ROCm) GPUs present on the host.
#   - Default reference configuration when no GPU is probed or AMD is found:
#     AMD Radeon AI PRO R9700 (gfx1201, ROCm 7.2).
# ==============================================================================
detect_gpu_hardware() {
  local requested="${_CLI_GPU_VENDOR:-auto}"
  requested="$(echo "$requested" | tr '[:upper:]' '[:lower:]')"

  local detected_vendor=""
  local detected_names=""
  local detected_count=0
  local detected_gfx=""

  if [[ "$requested" == "auto" ]]; then
    # 1. Check for NVIDIA GPUs via nvidia-smi or PCI bus
    if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
      detected_vendor="nvidia"
      detected_count="$(nvidia-smi -L 2>/dev/null | grep -c '^GPU ' || echo 1)"
      detected_names="$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | sort -u | paste -sd ', ' - || echo 'NVIDIA GPU')"
    elif command -v lspci >/dev/null 2>&1 && lspci -nn 2>/dev/null | grep -iE 'vga|3d|display' | grep -qi 'nvidia'; then
      detected_vendor="nvidia"
      detected_count="$(lspci -nn 2>/dev/null | grep -iE 'vga|3d|display' | grep -ci 'nvidia' || echo 1)"
      detected_names="$(lspci 2>/dev/null | grep -iE 'vga|3d|display' | grep -i 'nvidia' | sed -E 's/^[^:]+: //' | head -n 1)"
    # 2. Check for AMD GPUs via rocminfo, rocm-smi, or PCI bus
    elif command -v rocminfo >/dev/null 2>&1 && rocminfo 2>/dev/null | grep -q 'gfx[0-9]'; then
      detected_vendor="amd"
      detected_gfx="$(rocminfo 2>/dev/null | grep -oE 'gfx[0-9a-f]+' | grep -v '^gfx000$' | head -n 1 || true)"
      detected_count="$(rocminfo 2>/dev/null | grep -E 'Device Type:[[:space:]]+GPU' | wc -l | tr -d ' ' || echo 1)"
      detected_names="$(rocminfo 2>/dev/null | awk -F: '/Marketing Name:/ && $2 !~ /CPU|Ryzen|EPYC|Threadripper|Intel/ {gsub(/^[ \t]+/, "", $2); print $2}' | sort -u | paste -sd ', ' - || true)"
    elif command -v lspci >/dev/null 2>&1 && lspci -nn 2>/dev/null | grep -iE 'vga|display|processing' | grep -qiE 'amd|ati|radeon'; then
      detected_vendor="amd"
      detected_count="$(lspci -nn 2>/dev/null | grep -iE 'vga|display|processing' | grep -ciE 'amd|ati|radeon' || echo 1)"
      detected_names="$(lspci 2>/dev/null | grep -iE 'vga|display|processing' | grep -iE 'amd|ati|radeon' | sed -E 's/^[^:]+: //' | head -n 1)"
    else
      # Default reference fallback: author's AMD Radeon AI PRO R9700 (gfx1201) configuration
      detected_vendor="amd"
      detected_count=2
      detected_gfx="gfx1201"
      detected_names="AMD Radeon AI PRO R9700 (Default Reference Profile)"
    fi
  elif [[ "$requested" == "amd" || "$requested" == "rocm" ]]; then
    detected_vendor="amd"
    if command -v rocminfo >/dev/null 2>&1; then
      detected_gfx="$(rocminfo 2>/dev/null | grep -oE 'gfx[0-9a-f]+' | grep -v '^gfx000$' | head -n 1 || true)"
      detected_count="$(rocminfo 2>/dev/null | grep -E 'Device Type:[[:space:]]+GPU' | wc -l | tr -d ' ' || echo 2)"
      detected_names="$(rocminfo 2>/dev/null | awk -F: '/Marketing Name:/ && $2 !~ /CPU|Ryzen|EPYC|Threadripper|Intel/ {gsub(/^[ \t]+/, "", $2); print $2}' | sort -u | paste -sd ', ' - || true)"
    fi
  elif [[ "$requested" == "nvidia" || "$requested" == "cuda" ]]; then
    detected_vendor="nvidia"
    if command -v nvidia-smi >/dev/null 2>&1; then
      detected_count="$(nvidia-smi -L 2>/dev/null | grep -c '^GPU ' || echo 1)"
      detected_names="$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | sort -u | paste -sd ', ' - || echo 'NVIDIA CUDA GPU')"
    fi
  elif [[ "$requested" == "cpu" ]]; then
    detected_vendor="cpu"
    detected_count=0
    detected_names="CPU-Only Mode"
  else
    echo "!!! Invalid GPU_VENDOR='$requested'. Expected auto|amd|nvidia|cpu."
    exit 1
  fi

  export GPU_VENDOR="$detected_vendor"
  export GPU_COUNT="${GPU_COUNT:-${detected_count:-1}}"

  if [[ "$GPU_VENDOR" == "nvidia" ]]; then
    export GPU_NAME="${GPU_NAME:-${detected_names:-NVIDIA CUDA GPU}}"
    export AMD_GFX_TARGET=""
    export CUDA_PYTORCH_INDEX="${CUDA_PYTORCH_INDEX:-https://download.pytorch.org/whl/cu128}"
    export PYTORCH_WHEEL_INDEX="${PYTORCH_WHEEL_INDEX:-$CUDA_PYTORCH_INDEX}"
    export GPU_VISIBLE_VAR="CUDA_VISIBLE_DEVICES"
    export LLAMA_CMAKE_GPU_FLAGS="${LLAMA_CMAKE_GPU_FLAGS:--DGGML_CUDA=ON}"
    export PYTORCH_DOCKER_IMAGE="${PYTORCH_DOCKER_IMAGE:-pytorch/pytorch:latest}"
    export JULIA_GPU_PKG="CUDA"
  elif [[ "$GPU_VENDOR" == "cpu" ]]; then
    export GPU_NAME="CPU-Only (No GPU Acceleration)"
    export AMD_GFX_TARGET=""
    export PYTORCH_WHEEL_INDEX="${PYTORCH_WHEEL_INDEX:-https://download.pytorch.org/whl/cpu}"
    export GPU_VISIBLE_VAR="CUDA_VISIBLE_DEVICES"
    export LLAMA_CMAKE_GPU_FLAGS=""
    export PYTORCH_DOCKER_IMAGE="${PYTORCH_DOCKER_IMAGE:-pytorch/pytorch:latest}"
    export JULIA_GPU_PKG=""
  else
    # AMD ROCm (Default Reference: AMD Radeon AI PRO R9700 / gfx1201)
    export GPU_VENDOR="amd"
    export AMD_GFX_TARGET="${AMD_GFX_TARGET:-${detected_gfx:-gfx1201}}"
    export GPU_NAME="${GPU_NAME:-${detected_names:-AMD Radeon AI PRO R9700 ($AMD_GFX_TARGET)}}"
    export ROCM_PYTORCH_INDEX="${ROCM_PYTORCH_INDEX:-https://download.pytorch.org/whl/rocm7.2}"
    export PYTORCH_WHEEL_INDEX="${PYTORCH_WHEEL_INDEX:-$ROCM_PYTORCH_INDEX}"
    export GPU_VISIBLE_VAR="ROCR_VISIBLE_DEVICES"
    export LLAMA_CMAKE_GPU_FLAGS="${LLAMA_CMAKE_GPU_FLAGS:--DGGML_HIP=ON -DAMDGPU_TARGETS=$AMD_GFX_TARGET}"
    export PYTORCH_DOCKER_IMAGE="${PYTORCH_DOCKER_IMAGE:-rocm/pytorch:rocm10.2.0_ubuntu24.04_py3.12_pytorch_release_2.15.0}"
    export JULIA_GPU_PKG="AMDGPU"
  fi
}

detect_gpu_hardware

# --- Safety Guard: Verify Selected Storage Topology Is Properly Mounted & Writable ---
verify_storage_topology() {
  if [[ "$EUID" -eq 0 ]]; then
    echo "!!! Run this provisioner as your normal Ubuntu user (with sudo access), NOT as root."
    exit 1
  fi

  # Ensure SSD_ROOT exists and is owned by the current user
  if [[ ! -d "$SSD_ROOT" ]]; then
    echo ">>> Creating $SSD_ROOT (requires sudo once)..."
    sudo mkdir -p "$SSD_ROOT"
    sudo chown "$USER:$USER" "$SSD_ROOT"
  elif [[ ! -w "$SSD_ROOT" ]]; then
    sudo chown "$USER:$USER" "$SSD_ROOT"
  fi

  local root_dev home_dev data_dev
  root_dev="$(df --output=source / | tail -n 1)"
  home_dev="$(df --output=source "$HOME" | tail -n 1)"

  if [[ "$STORAGE_PROFILE" == "single-disk" ]]; then
    if [[ ! -d "$DATA_ROOT" ]]; then
      mkdir -p "$DATA_ROOT"
    elif [[ ! -w "$DATA_ROOT" ]]; then
      sudo chown "$USER:$USER" "$DATA_ROOT"
    fi
    data_dev="$(df --output=source "$DATA_ROOT" | tail -n 1)"
    local avail_gb
    avail_gb="$(df -BG --output=avail "$SSD_ROOT" | tail -n 1 | tr -dc '0-9')"
    echo ">>> Verified storage profile: [2] SINGLE-DISK UNIFIED"
    echo "    [Unified Root] $SSD_ROOT  (device: $data_dev | free: ${avail_gb:-?} GB)"
    echo "    [Data Tier   ] $DATA_ROOT (same disk, unified symlinks enabled)"
    if [[ -n "$avail_gb" && "$avail_gb" -lt 6000 ]]; then
      echo "    [ADVISORY] Single disk has ~${avail_gb} GB free. Full Pass 1 + Pass 2 uses ~5.8-7.5 TB."
      echo "               To fit smaller disks, disable bulky bulk-data stages as needed (e.g.:"
      echo "               STAGE_DATASETS=0 STAGE_PHYSICS_MATH_ARCHIVE=0 STAGE_ICLR_NEURIPS_ARCHIVE=0)."
    fi
  else
    if [[ ! -d "$HDD_MOUNT" ]] || ( ! mountpoint -q "$HDD_MOUNT" && [[ "$ALLOW_SAME_FILESYSTEM" -ne 1 ]] ); then
      echo "!!! ERROR: Dual-drive profile selected, but secondary bulk drive is not mounted at '$HDD_MOUNT'."
      echo "    Option A: Mount your secondary HDD (e.g. via setup_12tb_hdd-v2.sh --device /dev/sdX --mount $HDD_MOUNT)"
      echo "    Option B: Re-run with '--profile single-disk' to install everything onto one disk."
      echo "    Current block devices:"
      lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS || true
      exit 1
    fi

    data_dev="$(df --output=source "$HDD_MOUNT" | tail -n 1)"
    if [[ ( "$root_dev" == "$data_dev" || "$home_dev" == "$data_dev" ) && "$ALLOW_SAME_FILESYSTEM" -ne 1 ]]; then
      echo "!!! SAFETY ABORT: '$HDD_MOUNT' is on the SAME filesystem as '/' or '/home' ($data_dev)!"
      echo "    Refusing to write multi-terabyte datasets onto your boot SSD in dual-drive mode."
      echo "    Mount a dedicated bulk HDD at '$HDD_MOUNT' OR re-run with '--profile single-disk'."
      exit 1
    fi

    if [[ ! -d "$DATA_ROOT" ]]; then
      sudo mkdir -p "$DATA_ROOT"
      sudo chown "$USER:$USER" "$DATA_ROOT"
    elif [[ ! -w "$DATA_ROOT" ]]; then
      sudo chown "$USER:$USER" "$DATA_ROOT"
    fi

    echo ">>> Verified storage profile: [1] DUAL-DRIVE TIERED (Default)"
    echo "    [Fast Boot SSD] $SSD_ROOT  (device: $root_dev)"
    echo "    [Bulk Data HDD] $DATA_ROOT (device: $data_dev)"
  fi

  echo ">>> Active GPU backend:"
  echo "    [Vendor / Count] $GPU_VENDOR (${GPU_COUNT}x) | $GPU_NAME"
  echo "    [PyTorch Index ] $PYTORCH_WHEEL_INDEX"
  echo "    [Visibility Var] $GPU_VISIBLE_VAR | llama.cpp flags: ${LLAMA_CMAKE_GPU_FLAGS:-CPU-only}"
}

verify_storage_topology

# --- Hot Tier Paths (2 TB SSD: Active Toolchains, Envs, Lean, Qdrant, Workspace) ---
export ANACONDA_DIR="$SSD_ROOT/anaconda3"
export TOOLCHAINS_ROOT="$SSD_ROOT/toolchains"
export CPP_LIBS_DIR="$TOOLCHAINS_ROOT/cpp-libs"
export HASKELL_ROOT="$TOOLCHAINS_ROOT/haskell"
export JS_TS_ROOT="$TOOLCHAINS_ROOT/js-ts"
export PNPM_HOME="$JS_TS_ROOT/pnpm"
export NPM_CONFIG_PREFIX="$JS_TS_ROOT/npm-global"
export NODE_MAJOR="${NODE_MAJOR:-24}"   # 24 = Maintenance LTS (to Apr 2028); 26 = Active LTS (to Apr 2029)
export GHCUP_INSTALL_BASE_PREFIX="$HASKELL_ROOT"
export CABAL_DIR="$HASKELL_ROOT/cabal"
export STACK_ROOT="$HASKELL_ROOT/stack"
export UV_PYTHON_INSTALL_DIR="$TOOLCHAINS_ROOT/uv-python"
export RUST_ROOT="$TOOLCHAINS_ROOT/rust"
export CARGO_HOME="$TOOLCHAINS_ROOT/cargo"
export RUSTUP_HOME="$TOOLCHAINS_ROOT/rustup"
export LEAN_ROOT="$SSD_ROOT/lean"
export ELAN_HOME="$LEAN_ROOT/elan"
export LIB_ROOT="$SSD_ROOT/library"
export QDRANT_URL="${QDRANT_URL:-http://127.0.0.1:6333}"
export QDRANT_STORAGE_DIR="$LIB_ROOT/qdrant_storage"

# Hot GGUF Models (SSD by default for fast ~12s VRAM loading; optional HDD via MODELS_ON_HDD=1)
if [[ "$MODELS_ON_HDD" -eq 1 ]]; then
  export MODELS_DIR="$DATA_ROOT/models"
else
  export MODELS_DIR="$SSD_ROOT/models"
fi

# --- Cold / Bulk Data Tier Paths (12 TB HDD: Datasets, Knowledge, Caches, Archives) ---
export CACHE_ROOT="$DATA_ROOT/caches"
export DATASETS_DIR="$DATA_ROOT/datasets"
export CONFERENCES_DIR="$DATA_ROOT/conferences"
export ARXIV_DOMAINS_DIR="$DATA_ROOT/arxiv_domains"
export BOOKS_DIR="$DATA_ROOT/books"
export BOOKS_OPEN_ACCESS_DIR="$BOOKS_DIR/open_access"
export BOOKS_PERSONAL_DIR="$BOOKS_DIR/personal"
export PERSONAL_BOOKS_SRC="${PERSONAL_BOOKS_SRC:-}"        # Optional: source folder of your own books to rsync into $BOOKS_PERSONAL_DIR
export KNOWLEDGE_DIR="$DATA_ROOT/knowledge"
export ARCHIVE_DIR="$DATA_ROOT/archives"
export OGBENCH_DATA_DIR="$DATASETS_DIR/11_repro_labs/04_rl_world_models/ogbench_data"
export LEAN_GIT_MIRRORS="$DATA_ROOT/lean/git-mirrors"
export LEAN_DOMAIN_VAULTS_HDD="$DATA_ROOT/lean/domain-vaults"
export LEAN_BUILD_TIER2="${LEAN_BUILD_TIER2:-0}"       # 0=clone Tier-2 Lean repos as fast searchable source on HDD; 1=also lake build all 37 Tier-2 repos
export TAUCETI_TAG="${TAUCETI_TAG:-v4.38.0-rc2}"       # Audited TauCeti release tag (set "latest" to auto-detect newest v* tag)
export TAUCETI_KEEP_BRANCH="${TAUCETI_KEEP_BRANCH:-0}" # Set 1 to preserve an existing local TauCeti branch/build instead of checking out TAUCETI_TAG
export TAUCETI_SOURCE_BUILD="${TAUCETI_SOURCE_BUILD:-0}" # 0=use trusted prebuilt TauCeti olean cache (fast); 1=compile all ~20M lines from source
export INDEX_TAUCETI="${INDEX_TAUCETI:-1}"             # 1=index TauCeti (~1.12M decls) into Qdrant; set 0 to defer TauCeti indexing until Pass 2
export LIB_PDF_DIR="$DATA_ROOT/library/pdfs"
export LIB_LATEX_DIR="$DATA_ROOT/library/latex_src"

# Point ALL bulky download caches strictly to the 12 TB HDD so the SSD never fills up
export CONDA_PKGS_DIRS="$CACHE_ROOT/conda_pkgs"
export CONDA_REPODATA_USE_SHARDS=0
export CONDA_PLUGINS_USE_SHARDED_REPODATA=0
export CONDA_LOCAL_CHANNEL="$CACHE_ROOT/conda-channel"
export HF_HOME="$CACHE_ROOT/huggingface"
export HF_HUB_CACHE="$CACHE_ROOT/huggingface/hub"
export TORCH_HOME="$CACHE_ROOT/torch"
export FASTEMBED_CACHE_PATH="$CACHE_ROOT/fastembed"
export UV_TOOL_DIR="$TOOLCHAINS_ROOT/uv-tools"
export UV_TOOL_BIN_DIR="$TOOLCHAINS_ROOT/bin"
export UV_CACHE_DIR="$CACHE_ROOT/uv"
export PIP_CACHE_DIR="$CACHE_ROOT/pip"
export NPM_CONFIG_CACHE="$CACHE_ROOT/npm"
export PNPM_STORE_DIR="$CACHE_ROOT/pnpm-store"
export RUST_VENDOR_DIR="$CACHE_ROOT/rust-vendor"
export SCCACHE_DIR="$CACHE_ROOT/sccache"
export DOCKER_IMAGES_DIR="$CACHE_ROOT/docker_tarballs"
export BULK_TMPDIR="$CACHE_ROOT/tmp"

# Keep all local toolchains on PATH across every stage
export PATH="$TOOLCHAINS_ROOT/bin:$PNPM_HOME:$NPM_CONFIG_PREFIX/bin:$ELAN_HOME/bin:$HASKELL_ROOT/.ghcup/bin:$CABAL_DIR/bin:$CARGO_HOME/bin:$HOME/.local/bin:$HOME/.pixi/bin:$HOME/.juliaup/bin:$PATH"

# PyTorch wheel index is auto-selected by detect_gpu_hardware() (override via PYTORCH_WHEEL_INDEX / ROCM_PYTORCH_INDEX / CUDA_PYTORCH_INDEX)
export ROCM_PYTORCH_INDEX="${ROCM_PYTORCH_INDEX:-https://download.pytorch.org/whl/rocm7.2}"

# Optional credentials & tokens:
#   - GITHUB_TOKEN: raises GitHub API limit from 60 -> 5,000 req/hr for Stage 18
#   - OPENREVIEW_USERNAME / OPENREVIEW_PASSWORD: enables authenticated NeurIPS 2026 harvest in Stage 18
#   - HF_TOKEN: unlocks gated datasets (Stack v2, cais/hle, InternScenes layouts)
export HF_TOKEN="${HF_TOKEN:-}"
export GITHUB_TOKEN="${GITHUB_TOKEN:-}"
export OPENREVIEW_USERNAME="${OPENREVIEW_USERNAME:-}"
export OPENREVIEW_PASSWORD="${OPENREVIEW_PASSWORD:-}"

# Stage 18 (Complete Full-History NeurIPS [1987-2026] & ICLR [2013-2026] Archive) Tuning
export CONF_FULL_HISTORY="${CONF_FULL_HISTORY:-1}"        # 1=Full history: NeurIPS 1987-2026 (~40 yrs) + ICLR 2013-2026 (~14 yrs); 0=2022-2026 only
export CONF_MAX_REPO_MB="${CONF_MAX_REPO_MB:-250}"        # Skip outlier GitHub repos > 250 MB (stray checkpoints)
export CONF_CLONE_WORKERS="${CONF_CLONE_WORKERS:-6}"      # Parallel shallow git clone workers
export CONF_PDF_WORKERS="${CONF_PDF_WORKERS:-10}"         # Parallel OpenReview / NeurIPS / arXiv PDF download workers
export CONF_META_WORKERS="${CONF_META_WORKERS:-10}"       # Parallel proceedings.neurips.cc abstract metadata workers (1987-2020)
export CONF_FETCH_PDFS="${CONF_FETCH_PDFS:-1}"            # 1=download all ~56.5K PDFs (~170-300 GB total on HDD)
export CONF_CLONE_REPOS="${CONF_CLONE_REPOS:-1}"          # 1=shallow-clone all public GitHub repos (~430-1,020 GB total)

# Stage 19 (Repro Datasets) Tuning
export OBJAVERSE_SHARDS="${OBJAVERSE_SHARDS:-000-000 000-001}"  # ~53 GB per shard (2 shards = ~106 GB, ~10K .glb meshes)

# Stage 20 (Full-History 1991-2026 arXiv Vault — 36 Core + 7 Optional Extended Categories = 43 Categories) Tuning
export ARXIV_YEAR_MIN="${ARXIV_YEAR_MIN:-1991}"           # 1991=full arXiv history (incl. pre-Apr 2007 old-style IDs & legacy aliases)
export ARXIV_INCLUDE_EXTENDED_CATS="${ARXIV_INCLUDE_EXTENDED_CATS:-1}" # 1=also include gr-qc, hep-ph, math.CO, math.AC, math.GR, cs.LG, stat.ML
_ARXIV_CORE_36="hep-th quant-ph math-ph math.AG math.AT math.CT math.KT math.LO cs.LO hep-lat math.QA math.SG math.DG math.OC math.CV math.DS nlin.SI math.ST cs.IT cond-mat.mtrl-sci math.CA math.FA math.NA math.AP math.SP math.GT math.GN math.NT eess.SP math.PR stat.ME stat.CO math.OA math.RA math.RT math.MG"
_ARXIV_EXT_7="gr-qc hep-ph math.CO math.AC math.GR cs.LG stat.ML"
if [[ -z "${ARXIV_CATEGORIES:-}" ]]; then
  if [[ "$ARXIV_INCLUDE_EXTENDED_CATS" -eq 1 ]]; then
    export ARXIV_CATEGORIES="$_ARXIV_CORE_36 $_ARXIV_EXT_7"
  else
    export ARXIV_CATEGORIES="$_ARXIV_CORE_36"
  fi
fi
export ARXIV_FETCH_LATEX="${ARXIV_FETCH_LATEX:-1}"        # 1=filter lossless LaTeX into compressed Parquet (incremental-aware on backfill)
export ARXIV_FETCH_PDFS="${ARXIV_FETCH_PDFS:-1}"          # 1=download all matching 1991-2026 PDFs (modern + pre-2007 old-style GCS URLs)
export ARXIV_PDF_WORKERS="${ARXIV_PDF_WORKERS:-16}"       # Parallel GCS HTTPS PDF workers
export ARXIV_FETCH_SRC_TARS="${ARXIV_FETCH_SRC_TARS:-0}"  # Optional Bundle 3: set 1 to also pull raw source tarballs w/ figures (~270-560 GB)
export ARXIV_INSTALL_SAGEMATH="${ARXIV_INSTALL_SAGEMATH:-1}"  # 1=install dedicated lab-sagemath Conda env (~4 GB) for computational AG

# --- Stage Toggles (Override via env vars; 1=run, 0=skip) ---
STAGE_SYSTEM_AND_CPP="${STAGE_SYSTEM_AND_CPP:-1}"
STAGE_GPU_CHECK="${STAGE_GPU_CHECK:-${STAGE_ROCM_CHECK:-1}}"
STAGE_ROCM_CHECK="$STAGE_GPU_CHECK"
STAGE_ANACONDA_AND_ENVS="${STAGE_ANACONDA_AND_ENVS:-1}"
STAGE_LOCAL_CONDA_CHANNEL="${STAGE_LOCAL_CONDA_CHANNEL:-1}"
STAGE_PYTHON_UV_AND_RUST_JULIA="${STAGE_PYTHON_UV_AND_RUST_JULIA:-1}"
STAGE_RUST_FULL="${STAGE_RUST_FULL:-1}"
STAGE_HASKELL_FULL="${STAGE_HASKELL_FULL:-1}"
STAGE_JS_TS_THREEJS="${STAGE_JS_TS_THREEJS:-1}"
STAGE_AGENTS_AND_REPOS="${STAGE_AGENTS_AND_REPOS:-1}"
STAGE_LOCAL_MODELS="${STAGE_LOCAL_MODELS:-1}"
STAGE_LEAN_SOLVERS_AND_WORKSPACE="${STAGE_LEAN_SOLVERS_AND_WORKSPACE:-1}"
STAGE_LEAN_DOMAIN_VAULTS="${STAGE_LEAN_DOMAIN_VAULTS:-1}"
STAGE_LEAN_MCP_AND_SEARCH="${STAGE_LEAN_MCP_AND_SEARCH:-1}"
STAGE_RESEARCH_LIBRARY="${STAGE_RESEARCH_LIBRARY:-1}"
# Stage 13 compartmentalized sub-toggles (all resumable via SQLite checkpoints; never repeat completed work)
STAGE_13A_FETCH_PAPERS="${STAGE_13A_FETCH_PAPERS:-1}"
STAGE_13B_CLONE_REPROS="${STAGE_13B_CLONE_REPROS:-1}"
STAGE_13C_INDEX_PAPERS="${STAGE_13C_INDEX_PAPERS:-1}"
STAGE_13D_INDEX_LEAN="${STAGE_13D_INDEX_LEAN:-1}"
STAGE_13D_INDEX_TAUCETI="${STAGE_13D_INDEX_TAUCETI:-1}" # Separate resumable sub-phase after the 57 standard Lean vaults
STAGE_KILO_UNIFIED_CONFIG="${STAGE_KILO_UNIFIED_CONFIG:-1}"
STAGE_OFFLINE_MIRRORS="${STAGE_OFFLINE_MIRRORS:-1}"
STAGE_KNOWLEDGE_BASE="${STAGE_KNOWLEDGE_BASE:-1}"
STAGE_DATASETS="${STAGE_DATASETS:-1}"
STAGE_ICLR_NEURIPS_ARCHIVE="${STAGE_ICLR_NEURIPS_ARCHIVE:-1}"
# Stage 18 compartmentalized sub-toggles (all resumable via SQLite WAL checkpoints; never repeat completed 2022-2026 work)
STAGE_18A_OPENREVIEW="${STAGE_18A_OPENREVIEW:-1}"         # OpenReview API v1/v2 (ICLR 2017-2026 + NeurIPS 2021-2026 + optional 2013-2014)
STAGE_18B_HISTORICAL="${STAGE_18B_HISTORICAL:-1}"         # proceedings.neurips.cc (NeurIPS 1987-2020) + DBLP/arXiv (ICLR 2013-2016)
STAGE_18C_FILES_REPOS="${STAGE_18C_FILES_REPOS:-1}"       # Download pending camera-ready PDFs + shallow-clone pending GitHub repos
STAGE_18D_INDEX_CONF="${STAGE_18D_INDEX_CONF:-1}"         # Incremental checkpointed BF16 Qdrant indexer (skips already-indexed 2022-2026 papers)
STAGE_REPRO_DATASETS="${STAGE_REPRO_DATASETS:-1}"
STAGE_PHYSICS_MATH_ARCHIVE="${STAGE_PHYSICS_MATH_ARCHIVE:-1}"
# Stage 20 compartmentalized sub-toggles (all resumable via SQLite WAL checkpoints; never repeat completed work)
STAGE_20A_REPOS="${STAGE_20A_REPOS:-1}"           # Living encyclopedias, Lurie PDFs, HoTT & 70+ domain repos (skips existing)
STAGE_20B_TOOLS="${STAGE_20B_TOOLS:-1}"           # Optional SageMath Conda env + Agda/Cadabra2/E-Prover/Macaulay2/PARI-GP
STAGE_20C_METADATA="${STAGE_20C_METADATA:-1}"     # Download secemp9/arxiv-complete metadata (4.35 GB) + build SQLite manifest
STAGE_20D_HARVEST_FILES="${STAGE_20D_HARVEST_FILES:-1}" # Resumable LaTeX Parquet filter + parallel GCS PDFs (+ optional src)
STAGE_20E_INDEX_ARXIV="${STAGE_20E_INDEX_ARXIV:-1}"     # Dual-GPU BF16 gRPC checkpointed Qdrant indexer (deferred HNSW)
STAGE_20F_REFRESH_LEAN="${STAGE_20F_REFRESH_LEAN:-1}"   # Incremental checkpointed refresh of Stage 20 Lean repos only
STAGE_VISION_3D_COMBINATORIAL="${STAGE_VISION_3D_COMBINATORIAL:-1}"
# Stage 21 compartmentalized sub-toggles (Full 2D Vision, 3D Meshes/CAD/Scenes, Combinatorial Geometry & Graph Structures)
STAGE_21A_2D_VISION="${STAGE_21A_2D_VISION:-1}"                 # 2D images, camera geometry, 2D vector/CAD sketches & visual geometry VQA (~185 GB w/ ImageNet-1K)
STAGE_21B_3D_MESHES_SCENES="${STAGE_21B_3D_MESHES_SCENES:-1}"   # Thingi10K, Google Scanned Objects, CADBench, ShapeNetCore, ScanNet-Depth (~220-260 GB)
STAGE_21C_COMBINATORIAL_GEOM="${STAGE_21C_COMBINATORIAL_GEOM:-1}" # 474M 4D reflexive polytopes (Kreuzer-Skarke), 3-spheres/4-polytopes, knot invariants (~25-45 GB)
STAGE_21D_GRAPHS_TOPOLOGY="${STAGE_21D_GRAPHS_TOPOLOGY:-1}"     # OGB graph suite, TUDataset/graphs-datasets (ZINC/CSL/etc.), BREC 1-WL+ expressivity (~15-25 GB)
STAGE_GAMEDEV_UE5_BLENDER="${STAGE_GAMEDEV_UE5_BLENDER:-1}"
# Stage 22 compartmentalized sub-toggles (Game Creation & 3D Experience Pipeline: Blender 5.2 LTS + Unreal Engine 5.9 + MCPs)
STAGE_22A_BLENDER_AND_MCP="${STAGE_22A_BLENDER_AND_MCP:-1}"     # Blender 5.2 LTS (official Linux tarball) + offline mcp-for-blender venv & addon
STAGE_22B_UE5_AND_MCP="${STAGE_22B_UE5_AND_MCP:-1}"             # UE5 Linux deps, binary extraction (if zip present), EngineWire MCP + native UE 5.8/5.9 MCP
STAGE_22C_GAMEDEV_WORKSPACE="${STAGE_22C_GAMEDEV_WORKSPACE:-1}" # /srv/lab/gamedev-workspace + Kilo Code/VS Code MCP configs + game-architect mode
export GAMEDEV_ROOT="${GAMEDEV_ROOT:-$SSD_ROOT/gamedev-workspace}"
export BLENDER_DIR="${BLENDER_DIR:-$TOOLCHAINS_ROOT/blender}"
export UE5_DIR="${UE5_DIR:-$SSD_ROOT/unreal-engine}"
export UE5_ZIP_PATH="${UE5_ZIP_PATH:-}"                         # Optional: path to Linux_Unreal_Engine_5.*.zip downloaded from unrealengine.com/linux
export UE5_MCP_URL="${UE5_MCP_URL:-http://127.0.0.1:8090/mcp}"  # Native UE 5.8/5.9 Unreal MCP local HTTP endpoint
STAGE_RESEARCH_CURRICULUM="${STAGE_RESEARCH_CURRICULUM:-1}"
# Stage 23 compartmentalized sub-toggles (ICLR/NeurIPS ML Researcher Pedagogical Track & Reproducibility Harness)
STAGE_23A_REPRO_PACKAGES="${STAGE_23A_REPRO_PACKAGES:-1}"     # Install hydra-core, omegaconf, tyro, rliable, torchinfo, fvcore, calflops, SciencePlots, pingouin, pyinstrument
STAGE_23B_PAPER_TEMPLATES="${STAGE_23B_PAPER_TEMPLATES:-1}"   # Official ICLR 2026 + NeurIPS 2026 LaTeX templates & offline reproduction report kit
STAGE_23C_CURRICULUM_LABS="${STAGE_23C_CURRICULUM_LABS:-1}"   # /srv/lab/curriculum harness (repro_utils, compute_audit, stats_eval) + 6 ICLR/NeurIPS lab briefs + new-repro-lab.sh
export CURRICULUM_ROOT="${CURRICULUM_ROOT:-$SSD_ROOT/curriculum}"
STAGE_SCIENTIFIC_BOOKS="${STAGE_SCIENTIFIC_BOOKS:-1}"
# Stage 24 compartmentalized sub-toggles (Open-Access Scientific Books + Personal Book Drop-In Vault)
STAGE_24A_OPEN_ACCESS_BOOKS="${STAGE_24A_OPEN_ACCESS_BOOKS:-1}" # Download curated legal OA ML/Math/Physics/Logic/Lean textbooks onto 12 TB HDD
STAGE_24B_OAPEN_BULK="${STAGE_24B_OAPEN_BULK:-0}"               # Optional: set 1 to also harvest peer-reviewed STEM OA monographs via OAPEN/DOAB API
export OAPEN_MAX_BOOKS="${OAPEN_MAX_BOOKS:-150}"                # Max OAPEN/DOAB STEM books to fetch when STAGE_24B_OAPEN_BULK=1
STAGE_24D_MIT_OCW="${STAGE_24D_MIT_OCW:-1}"                     # Download & extract ALL MIT OCW courses (no video, ~65-85 GB on HDD)
export MIT_OCW_DEPTS="${MIT_OCW_DEPTS:-}"                       # Empty = ALL ~2,588 MIT OCW courses (Option 2); or set e.g. "18 8 6 3 15"
export MIT_OCW_WORKERS="${MIT_OCW_WORKERS:-4}"                  # Polite concurrent course ZIP downloaders
export MIT_OCW_DELAY="${MIT_OCW_DELAY:-0.4}"                    # Polite per-worker delay (seconds) between MIT OCW requests
export MIT_OCW_KEEP_ZIPS="${MIT_OCW_KEEP_ZIPS:-0}"              # 0=delete .zip after verified extraction (saves ~50% space); 1=keep .zip files
STAGE_24C_SYNC_AND_INDEX_BOOKS="${STAGE_24C_SYNC_AND_INDEX_BOOKS:-1}" # Sync optional PERSONAL_BOOKS_SRC + dual-GPU incrementally index OA + MIT OCW + personal books into Qdrant

UBUNTU_CODENAME="$(lsb_release -cs 2>/dev/null || echo noble)"
echo "=============================================================================="
echo ">>> Provisioning Dual-Drive Off-Grid Post-LLM Lab (v39) — Ubuntu $UBUNTU_CODENAME"
echo "=============================================================================="

# --- Create Hot-Tier (SSD) & Data-Tier (HDD) Directories + Transparent Symlinks ---
mkdir -p \
  "$SSD_ROOT"/agents/{repos,mcp_servers,configs} \
  "$SSD_ROOT"/envs \
  "$SSD_ROOT"/scripts \
  "$SSD_ROOT"/workspace \
  "$SSD_ROOT"/scratch-ssd \
  "$SSD_ROOT"/gamedev-workspace/{blender_assets,ue5_projects,exports} \
  "$SSD_ROOT"/unreal-engine \
  "$SSD_ROOT"/curriculum/{templates,repro_template/{configs,src,eval,paper},labs} \
  "$TOOLCHAINS_ROOT"/{bin,uv-tools,cpp-libs,uv-python,cargo,rustup,rust/{num-viz-template,backend-infra-template,systems-lowlevel-template,ml-rust-template,repos},haskell/{cabal,stack,num-workspace,gl-viz-template,repos},js-ts/{pnpm,npm-global,threejs-lab-template}} \
  "$LIB_ROOT"/{repos,qdrant_storage,logs} "$SSD_ROOT"/workspace/logs \
  "$LEAN_ROOT"/{elan,master-workspace,libraries,loogle-cache,leanexplore-data} \
  "$MODELS_DIR"/{gguf/nemochonk-95b,embeddings,baselines} \
  "$CACHE_ROOT"/{apt,wheels,huggingface/hub,torch,fastembed,uv,pip,npm,pnpm-store,rust-vendor,sccache,vsix,docker_tarballs,conda_pkgs,conda-channel/{linux-64,noarch},conda_packs,installers,tmp} \
  "$KNOWLEDGE_DIR"/{kiwix,arxiv,docs} \
  "$DATASETS_DIR"/{01_proto,02_text,03_math_formal,03b_lean_formal,04_reasoning,04b_lrm_rlvr,05_code,06_world_video,07_multimodal,08_science_graphs/the_well,09_audio_align,10_timeseries_robotics,11_repro_labs/{01_arch_probing,02_formal_reasoning,03_algo_graphs,04_rl_world_models/ogbench_data,05_3d_geometry,06_code_systems,07_science_failure_modes,08_materials_design},12_vision_3d_geom_graphs/{01_2d_vision_sketches,02_3d_meshes_cad_scenes,03_combinatorial_geometry,04_graph_structures}} \
  "$CONFERENCES_DIR"/{metadata,pdfs,repos,logs} \
  "$ARXIV_DOMAINS_DIR"/{metadata,latex_parquet,pdfs,src_tarballs,living_libraries/{encyclopedias,hott_formalizations,lurie_texts,geometry_opt_logic_repos,materials_analysis_repos,topo_nt_sp_prob_repos,oa_operads_tqft_topos_repos}} \
  "$BOOKS_DIR"/{open_access/{01_ml_dl_rl,02_math_algebra_topology_analysis,03_physics_qft_quantum,04_logic_hott_lean4,05_oapen_doab_stem,06_mit_ocw},personal} \
  "$ARCHIVE_DIR"/{checkpoints,experiments,rollouts} \
  "$LEAN_GIT_MIRRORS" \
  "$LEAN_DOMAIN_VAULTS_HDD" \
  "$LIB_PDF_DIR" \
  "$LIB_LATEX_DIR"

# Helper to create clean symlinks from SSD_ROOT -> DATA_ROOT (HDD) for unified paths
link_hdd() {
  local target="$1" link_path="$2"
  if [[ -L "$link_path" ]]; then
    ln -sfn "$target" "$link_path"
  elif [[ ! -e "$link_path" ]]; then
    ln -s "$target" "$link_path"
  fi
}

link_hdd "$DATASETS_DIR"     "$SSD_ROOT/datasets"
link_hdd "$CONFERENCES_DIR"  "$SSD_ROOT/conferences"
link_hdd "$ARXIV_DOMAINS_DIR" "$SSD_ROOT/arxiv-domains"
link_hdd "$BOOKS_DIR"         "$SSD_ROOT/books"
link_hdd "$KNOWLEDGE_DIR"    "$SSD_ROOT/knowledge"
link_hdd "$CACHE_ROOT"       "$SSD_ROOT/caches"
link_hdd "$ARCHIVE_DIR"      "$SSD_ROOT/archives"
link_hdd "$LEAN_GIT_MIRRORS" "$LEAN_ROOT/git-mirrors"
link_hdd "$LEAN_DOMAIN_VAULTS_HDD" "$LEAN_ROOT/domain-vaults"
link_hdd "$LIB_PDF_DIR"      "$LIB_ROOT/pdfs"
link_hdd "$LIB_LATEX_DIR"    "$LIB_ROOT/latex_src"
link_hdd "$RUST_VENDOR_DIR"  "$RUST_ROOT/vendor"
if [[ "$MODELS_ON_HDD" -eq 1 ]]; then
  link_hdd "$MODELS_DIR" "$SSD_ROOT/models"
fi

# Helper to load Conda shell hook safely whenever needed
load_conda() {
  if [[ -x "$ANACONDA_DIR/bin/conda" ]]; then
    eval "$("$ANACONDA_DIR/bin/conda" shell.bash hook)"
  else
    echo "!!! Conda not found at $ANACONDA_DIR. Enable STAGE_ANACONDA_AND_ENVS=1 first."
    return 1
  fi
}

# Helper to guarantee loopback Qdrant server (127.0.0.1:6333) is active before indexing
# Eliminates single-process .lock errors when multiple VS Code / Kilo Code agents query Qdrant concurrently!
ensure_qdrant_running() {
  mkdir -p "$QDRANT_STORAGE_DIR"
  if curl -fsS "$QDRANT_URL/collections" >/dev/null 2>&1; then
    return 0
  fi
  if command -v docker >/dev/null 2>&1; then
    if ! docker image inspect qdrant/qdrant:latest >/dev/null 2>&1; then
      docker pull qdrant/qdrant:latest
    fi
    docker rm -f lab-qdrant >/dev/null 2>&1 || true
    docker run -d --name lab-qdrant --restart unless-stopped \
      -p 127.0.0.1:6333:6333 -p 127.0.0.1:6334:6334 \
      -v "$QDRANT_STORAGE_DIR:/qdrant/storage" \
      qdrant/qdrant:latest >/dev/null
    for _ in $(seq 1 30); do
      if curl -fsS "$QDRANT_URL/collections" >/dev/null 2>&1; then
        echo "    [OK] Loopback Qdrant server ready at $QDRANT_URL (storage: $QDRANT_STORAGE_DIR)"
        return 0
      fi
      sleep 1
    done
  fi
  echo "!!! WARNING: Could not start lab-qdrant container at $QDRANT_URL."
  return 1
}

# ==============================================================================
# STAGE 1: CORE OS, FULL C/C++ TOOLCHAIN & NUMERICAL LIBRARIES, SOLVERS, DOCKER
# ==============================================================================
if [[ "$STAGE_SYSTEM_AND_CPP" -eq 1 ]]; then
  echo ">>> [Stage 1/20] Installing OS core, full C/C++/Fortran numerical stack, SMT solvers, LaTeX & Docker..."
  sudo apt-get update && sudo apt-get upgrade -y

  # 1A. Core compilers, build systems, debuggers, profilers, SMT solvers, utilities
  sudo apt-get install -y \
    build-essential gcc g++ gfortran dkms linux-headers-"$(uname -r)" \
    cmake ninja-build meson ccache clang clangd clang-format clang-tidy lld llvm lldb gdb valgrind \
    pkg-config autoconf automake libtool \
    z3 cvc5 opam glslang-tools \
    git git-lfs curl wget aria2 rsync rclone jq yq \
    tmux zsh htop btop iotop ncdu ripgrep fd-find tree unzip p7zip-full zstd \
    ufw nftables timeshift graphviz pandoc \
    python3-dev python3-venv python3-pip cython3 \
    texlive-full \
    dpkg-dev apt-rdepends \
    libtinfo-dev libnuma-dev zlib1g-dev \
    libssl-dev libffi-dev libsqlite3-dev libbz2-dev libreadline-dev libzstd-dev liblz4-dev

  # 1B. Exhaustive C/C++ Numerical, Algorithmic, Geometry, Graph, Optimization, ODE/PDE & HPC Libraries
  sudo apt-get install -y \
    libblas-dev liblapack-dev liblapacke-dev libopenblas-dev \
    libscalapack-mpi-dev libsuitesparse-dev libarpack2-dev libsuperlu-dev \
    libeigen3-dev libarmadillo-dev libboost-all-dev \
    libgsl-dev libfftw3-dev \
    libgmp-dev libmpfr-dev libmpc-dev \
    libglpk-dev libnlopt-cxx-dev \
    libsundials-dev \
    libhdf5-dev libnetcdf-dev \
    libopenmpi-dev openmpi-bin \
    libtbb-dev libhwloc-dev libomp-dev \
    libcgal-dev libqhull-dev \
    libz3-dev \
    pybind11-dev \
    libgl1-mesa-dev libglu1-mesa-dev freeglut3-dev libglew-dev libegl1-mesa-dev \
    libglfw3-dev libsdl2-dev libsdl2-gfx-dev libsdl2-ttf-dev libsdl2-image-dev libsdl2-mixer-dev \
    libx11-dev libxrandr-dev libxi-dev libxinerama-dev libxcursor-dev libxxf86vm-dev \
    libvulkan-dev vulkan-tools spirv-tools \
    libcairo2-dev libpango1.0-dev libgtk-3-dev libgirepository1.0-dev gobject-introspection \
    libfreetype-dev libfontconfig1-dev \
    gnuplot mesa-utils

  # Optional C/C++ scientific, algorithmic, graph, LP/MIP/QP, SIMD & profiling packages (best-effort across Ubuntu 24.04/26.04)
  for opt_pkg in \
    libxtensor-dev libxtl-dev libxsimd-dev libhwy-dev \
    coinor-libipopt-dev coinor-libclp-dev coinor-libcbc-dev libceres-dev \
    libpetsc-real-dev libslepc-real-dev libblis-dev \
    libflint-dev libqd-dev pari-gp \
    libigraph-dev liblemon-dev libmetis-dev libscotch-dev libgmsh-dev \
    libsymengine-dev libgtk-4-dev libmimalloc-dev heaptrack cppcheck \
    mold protobuf-compiler libprotobuf-dev musl-tools libclang-dev libudev-dev libasound2-dev; do
    sudo apt-get install -y "$opt_pkg" || echo "    [INFO] Optional apt package unavailable or skipped: $opt_pkg"
  done

  # 1C. Clone Exhaustive Header-Only & CMake C++ Numerical, Algorithmic, Geometry, Optimization, AD & HPC Source Libraries (SSD)
  cd "$CPP_LIBS_DIR"
  CPP_REPOS=(
    # Linear Algebra, Sparse Eigenvalues, Tensors, FFT & Multi-Dim Views
    "https://gitlab.com/libeigen/eigen.git"
    "https://github.com/yixuan/spectra.git"
    "https://github.com/xtensor-stack/xtensor.git"
    "https://github.com/xtensor-stack/xsimd.git"
    "https://github.com/xtensor-stack/xtl.git"
    "https://github.com/kokkos/mdspan.git"
    "https://github.com/mreineck/pocketfft.git"
    # Optimization (LP, MIP, QP, Conic/SDP, Quasi-Newton)
    "https://github.com/ERGO-Code/HiGHS.git"
    "https://github.com/osqp/osqp.git"
    "https://github.com/oxfordcontrol/Clarabel.cpp.git"
    "https://github.com/yixuan/LBFGSpp.git"
    # Automatic Differentiation (Header-Only Forward/Reverse + LLVM/ROCm Compiler-Level AD)
    "https://github.com/autodiff/autodiff.git"
    "https://github.com/EnzymeAD/Enzyme.git"
    # Computational Geometry, Spatial KD-Trees (incl. Manifolds) & Discrete Differential Geometry
    "https://github.com/jlblancoc/nanoflann.git"
    "https://github.com/nmwsharp/geometry-central.git"
    "https://github.com/libigl/libigl.git"
    # Algorithms, Ultra-Fast Hash/B-Tree Containers, Portable SIMD & Heterogeneous CPU/ROCm Parallelism
    "https://github.com/martinus/unordered_dense.git"
    "https://github.com/abseil/abseil-cpp.git"
    "https://github.com/google/highway.git"
    "https://github.com/taskflow/taskflow.git"
    "https://github.com/kokkos/kokkos.git"
    "https://github.com/kokkos/kokkos-kernels.git"
    "https://github.com/kokkos/kokkos-fft.git"
    # Tensor Algebra (SIMD), High-Dim ANN Search, Embeddable SAT, Symbolic Algebra & Fast PRNG
    "https://github.com/romeric/Fastor.git"
    "https://github.com/nmslib/hnswlib.git"
    "https://github.com/arminbiere/cadical.git"
    "https://github.com/symengine/symengine.git"
    "https://github.com/imneme/pcg-cpp.git"
    # C++ Real-Time GPU Visualization, Math & Plotting (OpenGL / Vulkan / Dear ImGui / ImPlot / GLM)
    "https://github.com/g-truc/glm.git"
    "https://github.com/ocornut/imgui.git"
    "https://github.com/epezent/implot.git"
    # Python Bindings, Formatting, Serialization, Unit Testing & Microbenchmarking
    "https://github.com/wjakob/nanobind.git"
    "https://github.com/pybind/pybind11.git"
    "https://github.com/nlohmann/json.git"
    "https://github.com/fmtlib/fmt.git"
    "https://github.com/gabime/spdlog.git"
    "https://github.com/catchorg/Catch2.git"
    "https://github.com/google/benchmark.git"
  )
  for url in "${CPP_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 --recurse-submodules --shallow-submodules "$url" "$name" || true
  done

  # 1D. Archive downloaded .deb packages onto the 12 TB HDD offline APT repository cache
  cp -n /var/cache/apt/archives/*.deb "$CACHE_ROOT/apt/" 2>/dev/null || true
  (cd "$CACHE_ROOT/apt" && dpkg-scanpackages . /dev/null | gzip -9c > Packages.gz) || true

  git lfs install

  # Install Docker Engine if missing
  if ! command -v docker >/dev/null 2>&1; then
    curl -fsSL https://get.docker.com | sudo sh
    sudo usermod -aG docker "$USER"
  fi

  # Install Node.js LTS (default Node 24 LTS; override via NODE_MAJOR=26 for Node 26 LTS)
  CURRENT_NODE_MAJOR="$(node -v 2>/dev/null | sed -E 's/^v([0-9]+).*/\1/' || echo 0)"
  if [[ "$CURRENT_NODE_MAJOR" -lt "$NODE_MAJOR" ]]; then
    curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | sudo -E bash -
    sudo apt-get install -y nodejs
  fi

  # Install uv (ultra-fast Python manager) & Pixi (Conda-forge lockfile manager)
  if ! command -v uv >/dev/null 2>&1; then
    curl -LsSf https://astral.sh/uv/install.sh | sh
  fi
  if ! command -v pixi >/dev/null 2>&1; then
    curl -fsSL https://pixi.sh/install.sh | bash
  fi
fi

# ==============================================================================
# STAGE 2: GPU DRIVER & SDK VERIFICATION (AUTO: AMD ROCm / NVIDIA CUDA / CPU)
# ==============================================================================
if [[ "$STAGE_GPU_CHECK" -eq 1 ]]; then
  echo ">>> [Stage 2/24] Verifying GPU backend: $GPU_VENDOR ($GPU_NAME)..."
  if [[ "$GPU_VENDOR" == "nvidia" ]]; then
    if ! command -v nvidia-smi >/dev/null 2>&1; then
      echo "!!! NVIDIA driver (nvidia-smi) not detected. Install the NVIDIA driver & CUDA toolkit for $UBUNTU_CODENAME:"
      echo "    sudo ubuntu-drivers install && sudo apt-get install -y nvidia-cuda-toolkit"
      echo "    For GPU Docker containers, also install nvidia-container-toolkit."
    else
      nvidia-smi || true
      command -v nvcc >/dev/null 2>&1 && nvcc --version || \
        echo "    [INFO] nvcc not found — install 'nvidia-cuda-toolkit' (or CUDA 12.8+ from developer.nvidia.com) to compile llama.cpp with -DGGML_CUDA=ON."
    fi
  elif [[ "$GPU_VENDOR" == "amd" ]]; then
    if ! command -v rocminfo >/dev/null 2>&1; then
      echo "!!! ROCm not detected. Download the latest amdgpu-install .deb for $UBUNTU_CODENAME from:"
      echo "    https://repo.radeon.com/amdgpu-install/"
      echo "    Then run: sudo apt install ./amdgpu-install_*.deb && sudo amdgpu-install --usecase=rocm -y"
      echo "    BIOS checklist: Enable Above 4G Decoding & Resizable BAR; Disable CSM & Secure Boot."
      if [[ "$AMD_GFX_TARGET" == "gfx1201" ]]; then
        echo "    CRITICAL: Do NOT set HSA_OVERRIDE_GFX_VERSION for Radeon AI PRO R9700 (gfx1201)."
      fi
    else
      rocm-smi || true
      rocminfo | grep -E "Name:|Marketing Name:" | head -n 12 || true
      # Ensure full native C++/HIP GPU numerical & parallel algorithm libraries are installed offline
      if ! dpkg -s rocm-hip-sdk >/dev/null 2>&1; then
        echo "    Installing rocm-hip-sdk for native C++/HIP GPU numerical & parallel algorithms..."
        sudo apt-get install -y rocm-hip-sdk || {
          for rocm_lib in rocblas-dev hipblas-dev rocsolver-dev rocsparse-dev rocfft-dev hipfft-dev rocrand-dev rocthrust-dev rocprim-dev hipcub-dev rocalution-dev; do
            sudo apt-get install -y "$rocm_lib" 2>/dev/null || true
          done
        }
      fi
    fi
    sudo usermod -aG render,video "$USER" || true
  else
    echo "    [INFO] Running in CPU-only mode (GPU_VENDOR=cpu); skipping GPU driver verification."
  fi
fi

# ==============================================================================
# STAGE 3: ANACONDA3 ON SSD + 5 ENVS + CONDA-PACK SNAPSHOTS ON 12 TB HDD
# ==============================================================================
if [[ "$STAGE_ANACONDA_AND_ENVS" -eq 1 ]]; then
  echo ">>> [Stage 3/20] Installing Anaconda3 (SSD) & caching installers/packs (HDD)..."
  ANACONDA_INSTALLER="Anaconda3-2026.07-1-Linux-x86_64.sh"
  INSTALLER_PATH="$CACHE_ROOT/installers/$ANACONDA_INSTALLER"

  if [[ ! -f "$INSTALLER_PATH" ]]; then
    curl -fL "https://repo.anaconda.com/archive/$ANACONDA_INSTALLER" -o "$INSTALLER_PATH" || {
      echo "    Exact filename not found; fetching latest Linux-x86_64 Anaconda3 installer..."
      LATEST="$(curl -s https://repo.anaconda.com/archive/ | grep -oE 'Anaconda3-[0-9]{4}\.[0-9]{2}-[0-9]+-Linux-x86_64\.sh' | sort -V | tail -n 1)"
      INSTALLER_PATH="$CACHE_ROOT/installers/$LATEST"
      curl -fL "https://repo.anaconda.com/archive/$LATEST" -o "$INSTALLER_PATH"
    }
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

  conda install -y -n base conda-pack conda-index mamba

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

# ==============================================================================
# STAGE 4: BUILD LOCAL OFFLINE CONDA CHANNEL ON 12 TB HDD + SEAL SCRIPT
# ==============================================================================
if [[ "$STAGE_LOCAL_CONDA_CHANNEL" -eq 1 ]]; then
  echo ">>> [Stage 4/20] Indexing local offline Conda channel on HDD ($CONDA_LOCAL_CHANNEL)..."
  load_conda

  find "$CONDA_PKGS_DIRS" -maxdepth 1 -type f \( -name "*.conda" -o -name "*.tar.bz2" \) \
    -exec cp -n {} "$CONDA_LOCAL_CHANNEL/linux-64/" \;

  # Prefetch extra wide-variety scientific libraries without installing them into base
  conda create -y --download-only -n _tmp_prefetch python=3.12 \
    biopython astropy scikit-optimize lifelines jaxlib fenics-dolfinx || true
  conda env remove -y -n _tmp_prefetch 2>/dev/null || true

  find "$CONDA_PKGS_DIRS" -maxdepth 1 -type f \( -name "*.conda" -o -name "*.tar.bz2" \) \
    -exec cp -n {} "$CONDA_LOCAL_CHANNEL/linux-64/" \;
  conda index --threads=1 "$CONDA_LOCAL_CHANNEL"

  cat << EOF > "$SSD_ROOT/scripts/seal-conda-offline.sh"
#!/usr/bin/env bash
set -euo pipefail
cat << 'CONDARC' > "\$HOME/.condarc"
offline: true
local_repodata_ttl: 0
repodata_use_shards: false
default_channels: []
channels:
  - file://$CONDA_LOCAL_CHANNEL
pkgs_dirs:
  - $CONDA_PKGS_DIRS
solver: libmamba
CONDARC
echo ">>> Conda is now sealed to offline local channel on HDD: $CONDA_LOCAL_CHANNEL"
EOF
  chmod +x "$SSD_ROOT/scripts/seal-conda-offline.sh"
fi

# ==============================================================================
# STAGE 5: MULTI-VERSION LOCAL PYTHON (UV), RUST & JULIA ON SSD
# ==============================================================================
if [[ "$STAGE_PYTHON_UV_AND_RUST_JULIA" -eq 1 ]]; then
  echo ">>> [Stage 5/20] Installing local Python 3.11/3.12/3.13 (uv), Rust, Julia, & fast ML envs (SSD)..."

  # Cache standalone relocatable Python 3.11, 3.12, 3.13 runtimes on SSD
  uv python install 3.11 3.12 3.13

  # (Full Rust toolchain, CLIs, templates & offline crate vault now live in dedicated Stage 5B: STAGE_RUST_FULL)

  # Julia (Scientific ML, AD, Differential Equations & AMDGPU)
  if ! command -v julia >/dev/null 2>&1; then
    curl -fsSL https://install.julialang.org | sh -s -- -y
  fi
  # Core Julia SciML / GPU / Algebra stack (kept isolated from version-sensitive Enzyme & TensorCategories)
  julia -e 'using Pkg; Pkg.add(["Lux", "Flux", "DifferentialEquations", "StochasticDiffEq", "Zygote", "BenchmarkTools", "Plots", "ITensors", "ITensorMPS", "Manifolds", "Manopt", "GeometricIntegrators", "ApproxFun", "Gridap", "FFTW", "Distributions", "Turing", "Catlab", "Oscar"])' || true
  if [[ -n "$JULIA_GPU_PKG" ]]; then
    julia -e "using Pkg; Pkg.add("$JULIA_GPU_PKG")" || echo "    [INFO] Optional Julia GPU package ($JULIA_GPU_PKG) skipped."
  fi
  # Optional Julia packages that frequently lag behind the newest Julia / Oscar minor release
  julia -e 'using Pkg; Pkg.add("Enzyme")' || echo "    [INFO] Julia Enzyme skipped/partial on current Julia release (use 'juliaup add lts' for full Enzyme.jl support)."
  julia -e 'using Pkg; Pkg.add("TensorCategories")' || echo "    [INFO] Julia TensorCategories skipped/partial due to upstream Oscar version lag."

  # Primary uv PyTorch/ROCm + Numerical Virtualenv (active env on SSD; wheel cache on HDD)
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

  # Isolated uv JAX + Flax/Equinox/Diffrax/Lineax/Optimistix environment
  [[ -d "$SSD_ROOT/envs/jax-core" ]] || uv venv "$SSD_ROOT/envs/jax-core" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/jax-core/bin/python" \
    jax flax optax equinox diffrax distrax lineax optimistix brax ott-jax einops matplotlib jupyterlab || true
  uv pip install --python "$SSD_ROOT/envs/jax-core/bin/python" git+https://github.com/google-deepmind/kfac-jax.git || true
  uv pip install --python "$SSD_ROOT/envs/jax-core/bin/python" kymatio finufft numpyro blackjax || true

  deactivate
fi

# ==============================================================================
# STAGE 5B: FULL RUST TOOLCHAIN (STABLE+NIGHTLY, MIRI, WASM/MUSL), SYSTEMS/INFRA/
#           BACKEND/ML CRATE VAULT (HDD VENDORED) & OFFLINE STARTER TEMPLATES
# ==============================================================================
if [[ "$STAGE_RUST_FULL" -eq 1 ]]; then
  echo ">>> [Stage 5B/20] Installing full Rust toolchain, CLIs, 4 project templates & offline crate vendor vault..."
  export CARGO_NET_OFFLINE=false

  # 5B.1 Ensure native linkers, protoc (gRPC/tonic), libclang (bindgen), musl & audio/udev dev headers exist
  for rust_sys_pkg in mold protobuf-compiler libprotobuf-dev musl-tools libclang-dev libudev-dev libasound2-dev pkg-config; do
    if ! dpkg -s "$rust_sys_pkg" >/dev/null 2>&1; then
      sudo apt-get install -y "$rust_sys_pkg" 2>/dev/null || echo "    [INFO] Optional Rust system pkg skipped: $rust_sys_pkg"
    fi
  done

  # 5B.2 Install full rustup (stable + nightly), offline docs/src/analyzer/miri, & static/WASM targets
  if [[ ! -x "$CARGO_HOME/bin/rustup" ]]; then
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | \
      RUSTUP_HOME="$RUSTUP_HOME" CARGO_HOME="$CARGO_HOME" \
      sh -s -- -y --no-modify-path --default-toolchain stable --profile default
  else
    rustup update stable || true
  fi

  rustup default stable
  rustup component add rust-src rust-analyzer clippy rustfmt llvm-tools-preview rust-docs || true
  rustup target add wasm32-unknown-unknown wasm32-wasip2 x86_64-unknown-linux-musl || true

  # Install nightly alongside stable (for miri UB-checking, cargo-expand, unstable SIMD & benchmarks)
  rustup toolchain install nightly --profile minimal --component rust-src clippy rustfmt miri llvm-tools-preview || true

  rustc --version
  cargo --version
  rust-analyzer --version || true

  # 5B.3 Configure fast native linker (mold -> lld fallback) in $CARGO_HOME/config.toml
  mkdir -p "$CARGO_HOME"
  if [[ ! -f "$CARGO_HOME/config.toml" ]]; then
    if command -v clang >/dev/null 2>&1 && command -v mold >/dev/null 2>&1; then
      cat << 'EOF' > "$CARGO_HOME/config.toml"
[target.x86_64-unknown-linux-gnu]
linker = "clang"
rustflags = ["-C", "link-arg=-fuse-ld=mold"]
EOF
    elif command -v clang >/dev/null 2>&1 && command -v lld >/dev/null 2>&1; then
      cat << 'EOF' > "$CARGO_HOME/config.toml"
[target.x86_64-unknown-linux-gnu]
linker = "clang"
rustflags = ["-C", "link-arg=-fuse-ld=lld"]
EOF
    fi
  fi

  # 5B.4 Install 2026 Rust Developer, Systems, Low-Level, Infra & FFI CLI Toolchain
  # Uses cargo-binstall for fast prebuilt binaries, falling back to `cargo install --locked`
  if ! command -v cargo-binstall >/dev/null 2>&1; then
    curl -L --proto '=https' --tlsv1.2 -sSf \
      https://raw.githubusercontent.com/cargo-bins/cargo-binstall/main/install-from-binstall-release.sh | \
      CARGO_HOME="$CARGO_HOME" bash || cargo install --locked cargo-binstall || true
  fi

  RUST_CLIS=(
    cargo-nextest
    bacon
    sccache
    cargo-expand
    cargo-show-asm
    flamegraph
    cargo-llvm-cov
    cargo-deny
    cargo-audit
    cargo-machete
    cargo-watch
    just
    hyperfine
    bindgen-cli
    cbindgen
    wasm-pack
    tokei
    ripgrep
    fd-find
    bat
    glasgow
  )
  for tool in "${RUST_CLIS[@]}"; do
    if command -v cargo-binstall >/dev/null 2>&1; then
      cargo binstall -y --no-confirm "$tool" 2>/dev/null || cargo install --locked "$tool" || echo "    [INFO] Optional Rust CLI skipped: $tool"
    else
      cargo install --locked "$tool" || echo "    [INFO] Optional Rust CLI skipped: $tool"
    fi
  done
  # Install sqlx-cli (Postgres + SQLite migrations via rustls)
  if command -v cargo-binstall >/dev/null 2>&1; then
    cargo binstall -y --no-confirm sqlx-cli 2>/dev/null || \
      cargo install --locked sqlx-cli --no-default-features --features rustls,postgres,sqlite || true
  else
    cargo install --locked sqlx-cli --no-default-features --features rustls,postgres,sqlite || true
  fi

  # 5B.5 Create 4 Conflict-Free Rust Templates Covering Lab Research + Low-Level / Infra / Backend Work
  # Using `cargo add` guarantees exact latest 2026 semver resolution with zero hardcoded stale pins!

  # --- Template 1: Numerical Computing, Algorithms, Scientific Data & GPU/Plot/TUI Visualization ---
  RUST_TPL_NUM="$RUST_ROOT/num-viz-template"
  if [[ ! -f "$RUST_TPL_NUM/.lab_ready" ]]; then
    echo "    [Rust 1/4] Building & resolving num-viz-template (algorithms, faer/nalgebra/ndarray, wgpu/egui/ratatui)..."
    rm -rf "$RUST_TPL_NUM"
    mkdir -p "$RUST_TPL_NUM"
    (
      cd "$RUST_TPL_NUM"
      cargo init --edition 2024 --name offgrid-rs-num-viz || cargo init --name offgrid-rs-num-viz
      cargo add rayon crossbeam parking_lot dashmap ahash hashbrown smallvec indexmap bitvec ordered-float itertools petgraph || true
      cargo add rand rand_distr rand_chacha serde --features serde/derive || true
      cargo add serde_json bincode bytemuck --features bytemuck/derive || true
      cargo add zerocopy --features zerocopy/derive || true
      cargo add rkyv anyhow thiserror indicatif memmap2 || true
      cargo add clap --features clap/derive || true
      cargo add faer nalgebra ndarray num-traits num-complex statrs rustfft realfft glam kiddo || true
      cargo add parry3d rapier3d arrow parquet safetensors image plotters || true
      cargo add wgpu winit egui eframe egui_plot ratatui crossterm || true
      cargo add --dev criterion proptest approx || true

      cat << 'EOF' > src/main.rs
use faer::Mat;
use rayon::prelude::*;

fn main() {
    let n = 4;
    let a = Mat::<f64>::from_fn(n, n, |i, j| if i == j { 4.0 } else { 0.5 });
    let sum_sq: f64 = (0..10_000u64)
        .into_par_iter()
        .map(|k| ((k as f64) * 1e-4).sin().powi(2))
        .sum();
    println!(
        "Off-Grid Rust Numerical & GPU Viz Template OK | faer trace={:.2} | rayon sum={:.6}",
        (0..n).map(|i| a[(i, i)]).sum::<f64>(),
        sum_sq
    );
}
EOF
      cargo generate-lockfile
      cargo check
    ) && touch "$RUST_TPL_NUM/.lab_ready" || echo "    [WARN] num-viz-template partial resolution — inspect $RUST_TPL_NUM."
  fi

  # --- Template 2: Production Backend, Microservices, Async Networking, SQL/gRPC/QUIC & Observability ---
  RUST_TPL_BE="$RUST_ROOT/backend-infra-template"
  if [[ ! -f "$RUST_TPL_BE/.lab_ready" ]]; then
    echo "    [Rust 2/4] Building & resolving backend-infra-template (tokio, axum, tonic/gRPC, sqlx, quinn, tracing/metrics/otel)..."
    rm -rf "$RUST_TPL_BE"
    mkdir -p "$RUST_TPL_BE"
    (
      cd "$RUST_TPL_BE"
      cargo init --edition 2024 --name offgrid-rs-backend || cargo init --name offgrid-rs-backend
      cargo add tokio --features full || true
      cargo add tokio-util --features full || true
      cargo add tokio-stream futures async-trait bytes || true
      cargo add hyper --features full || true
      cargo add hyper-util --features full || true
      cargo add http http-body-util || true
      cargo add tower --features full || true
      cargo add tower-http --features full || true
      cargo add axum --features ws,macros || true
      cargo add tonic prost || true
      cargo add --build tonic-build || true
      cargo add reqwest --no-default-features --features rustls-tls,json,stream || cargo add reqwest --features json,stream || true
      cargo add quinn rustls socket2 hickory-resolver || true
      cargo add sqlx --features runtime-tokio,tls-rustls,postgres,sqlite,macros,uuid,chrono || \
        cargo add sqlx --features runtime-tokio,postgres,sqlite || true
      cargo add serde --features serde/derive || true
      cargo add serde_json toml rmp-serde rkyv || true
      cargo add zerocopy --features zerocopy/derive || true
      cargo add uuid --features v4,v7,serde || true
      cargo add ulid jiff zstd lz4_flex flate2 || true
      cargo add chrono --features serde || true
      cargo add tracing metrics metrics-exporter-prometheus opentelemetry tracing-opentelemetry || true
      cargo add tracing-subscriber --features env-filter,json || true
      cargo add anyhow thiserror config dotenvy || true
      cargo add miette --features fancy || true
      cargo add clap --features clap/derive || true
      cargo add jsonwebtoken argon2 blake3 sha2 hmac ed25519-dalek zeroize secrecy || true
      cargo add --dev criterion proptest insta wiremock tokio-test || true

      cat << 'EOF' > src/main.rs
use axum::{routing::get, Json, Router};
use serde::Serialize;
use tokio::net::TcpListener;
use tracing::info;

#[derive(Serialize)]
struct Health {
    status: &'static str,
    service: &'static str,
}

async fn health() -> Json<Health> {
    Json(Health {
        status: "ok",
        service: "offgrid-rs-backend",
    })
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt::init();
    let app = Router::new().route("/health", get(health));
    let addr = "127.0.0.1:3000";
    info!("Listening on http://{addr}");
    let listener = TcpListener::bind(addr).await?;
    axum::serve(listener, app).await?;
    Ok(())
}
EOF
      cargo generate-lockfile
      cargo check
    ) && touch "$RUST_TPL_BE/.lab_ready" || echo "    [WARN] backend-infra-template partial resolution — inspect $RUST_TPL_BE."
  fi

  # --- Template 3: Low-Level Linux Systems, io_uring, Embedded Storage Engines, Lock-Free & FFI ---
  RUST_TPL_SYS="$RUST_ROOT/systems-lowlevel-template"
  if [[ ! -f "$RUST_TPL_SYS/.lab_ready" ]]; then
    echo "    [Rust 3/4] Building & resolving systems-lowlevel-template (io_uring, nix, redb/fjall/rusqlite, lock-free, pyo3/cxx/wasmtime)..."
    rm -rf "$RUST_TPL_SYS"
    mkdir -p "$RUST_TPL_SYS"
    (
      cd "$RUST_TPL_SYS"
      cargo init --edition 2024 --name offgrid-rs-systems || cargo init --name offgrid-rs-systems
      cargo add io-uring libc memmap2 socket2 signal-hook bytes || true
      cargo add nix --features fs,process,signal,socket,mman,sched,ioctl || cargo add nix || true
      cargo add zerocopy --features zerocopy/derive || true
      cargo add bytemuck --features bytemuck/derive || true
      cargo add rkyv crc32fast blake3 zstd lz4_flex || true
      cargo add crossbeam parking_lot dashmap flume arc-swap rayon lock_api mimalloc tikv-jemallocator || true
      cargo add rusqlite --features bundled || true
      cargo add redb fjall || true
      cargo add pyo3 cxx wasmtime || true
      cargo add anyhow thiserror tracing || true
      cargo add --dev loom proptest criterion tempfile || true

      cat << 'EOF' > src/main.rs
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

fn main() -> anyhow::Result<()> {
    let counter = Arc::new(AtomicU64::new(0));
    let handles: Vec<_> = (0..4)
        .map(|_| {
            let c = Arc::clone(&counter);
            std::thread::spawn(move || {
                for _ in 0..10_000 {
                    c.fetch_add(1, Ordering::Relaxed);
                }
            })
        })
        .collect();
    for h in handles {
        h.join().expect("worker panicked");
    }
    let hash = blake3::hash(b"offgrid-rust-systems");
    println!(
        "Off-Grid Rust Low-Level Systems Template OK | atomic_count={} | blake3={}",
        counter.load(Ordering::Relaxed),
        hash.to_hex()
    );
    Ok(())
}
EOF
      cargo generate-lockfile
      cargo check
    ) && touch "$RUST_TPL_SYS/.lab_ready" || echo "    [WARN] systems-lowlevel-template partial resolution — inspect $RUST_TPL_SYS."
  fi

  # --- Template 4: Rust-Native Deep Learning & Inference (Burn 0.22+ / Candle / Tokenizers) ---
  RUST_TPL_ML="$RUST_ROOT/ml-rust-template"
  if [[ ! -f "$RUST_TPL_ML/.lab_ready" ]]; then
    echo "    [Rust 4/4] Resolving ml-rust-template (burn, candle-core/nn, tokenizers, safetensors)..."
    rm -rf "$RUST_TPL_ML"
    mkdir -p "$RUST_TPL_ML"
    (
      cd "$RUST_TPL_ML"
      cargo init --edition 2024 --name offgrid-rs-ml || cargo init --name offgrid-rs-ml
      cargo add safetensors tokenizers anyhow serde --features serde/derive || true
      cargo add candle-core candle-nn candle-transformers || true
      cargo add burn --features wgpu,autodiff,train || cargo add burn || true
      cargo generate-lockfile || true
      cargo check || echo "    [INFO] ml-rust-template partial check — crates still vendored when lockfile present."
    ) && touch "$RUST_TPL_ML/.lab_ready" || true
  fi

  # 5B.6 Vendor ALL Resolved Template Dependency Graphs into ONE Unified Offline HDD Vault ($RUST_VENDOR_DIR)
  echo "    Vendoring all Rust crates across templates into 12 TB HDD ($RUST_VENDOR_DIR)..."
  VALID_MANIFESTS=()
  for tpl in "$RUST_TPL_NUM" "$RUST_TPL_BE" "$RUST_TPL_SYS" "$RUST_TPL_ML"; do
    if [[ -f "$tpl/Cargo.lock" ]]; then
      VALID_MANIFESTS+=("$tpl/Cargo.toml")
    fi
  done
  if [[ "${#VALID_MANIFESTS[@]}" -gt 0 ]]; then
    PRIMARY_DIR="$(dirname "${VALID_MANIFESTS[0]}")"
    SYNC_ARGS=()
    for m in "${VALID_MANIFESTS[@]:1}"; do
      SYNC_ARGS+=(--sync "$m")
    done
    (
      cd "$PRIMARY_DIR"
      cargo vendor --versioned-dirs "${SYNC_ARGS[@]}" "$RUST_VENDOR_DIR" > "$RUST_ROOT/vendor-config.toml"
    )
    CRATE_CNT="$(find "$RUST_VENDOR_DIR" -mindepth 1 -maxdepth 1 -type d | wc -l)"
    echo "    [OK] Vendored $CRATE_CNT crate versions offline into $RUST_VENDOR_DIR!"
  fi

  # 5B.7 Clone Canonical Offline Rust Books, Async/Infra, Query Engine, Numerical & GPU Reference Repos (SSD)
  cd "$RUST_ROOT/repos"
  RUST_REPOS=(
    "https://github.com/rust-lang/book.git"
    "https://github.com/rust-lang/nomicon.git"
    "https://github.com/tokio-rs/tokio.git"
    "https://github.com/tokio-rs/axum.git"
    "https://github.com/tokio-rs/mini-redis.git"
    "https://github.com/hyperium/tonic.git"
    "https://github.com/apache/datafusion.git"
    "https://github.com/tracel-ai/burn.git"
    "https://github.com/huggingface/candle.git"
    "https://github.com/sarah-ek/faer-rs.git"
    "https://github.com/gfx-rs/wgpu.git"
    "https://github.com/emilk/egui.git"
  )
  for url in "${RUST_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 "$url" "$name" || true
  done

  # 5B.8 Offline Rust Project Scaffolder Script
  cat << EOF > "$SSD_ROOT/scripts/new-offline-rust-project.sh"
#!/usr/bin/env bash
set -euo pipefail
TEMPLATE="\${1:?Usage: \$0 <num-viz|backend-infra|systems-lowlevel|ml-rust> /path/to/new_rust_project}"
PROJ_DIR="\${2:?Usage: \$0 <num-viz|backend-infra|systems-lowlevel|ml-rust> /path/to/new_rust_project}"

case "\$TEMPLATE" in
  num-viz)          SRC_TPL="$RUST_ROOT/num-viz-template" ;;
  backend-infra)    SRC_TPL="$RUST_ROOT/backend-infra-template" ;;
  systems-lowlevel) SRC_TPL="$RUST_ROOT/systems-lowlevel-template" ;;
  ml-rust)          SRC_TPL="$RUST_ROOT/ml-rust-template" ;;
  *)
    echo "!!! Unknown template '\$TEMPLATE'. Choose: num-viz | backend-infra | systems-lowlevel | ml-rust"
    exit 1
    ;;
esac

mkdir -p "\$PROJ_DIR/.cargo" "\$PROJ_DIR/src"
cp "\$SRC_TPL/Cargo.toml" "\$PROJ_DIR/"
[[ -f "\$SRC_TPL/Cargo.lock" ]] && cp "\$SRC_TPL/Cargo.lock" "\$PROJ_DIR/"
cp -r "\$SRC_TPL/src/." "\$PROJ_DIR/src/"

cat << 'CARGOCFG' > "\$PROJ_DIR/.cargo/config.toml"
[net]
offline = true

[source.crates-io]
replace-with = "vendored-sources"

[source.vendored-sources]
directory = "$RUST_VENDOR_DIR"
CARGOCFG

if command -v clang >/dev/null 2>&1 && command -v mold >/dev/null 2>&1; then
  cat << 'MOLDCFG' >> "\$PROJ_DIR/.cargo/config.toml"

[target.x86_64-unknown-linux-gnu]
linker = "clang"
rustflags = ["-C", "link-arg=-fuse-ld=mold"]
MOLDCFG
fi

echo ">>> Created offline Rust (\$TEMPLATE) project at \$PROJ_DIR"
echo ">>> Build & test 100% offline:"
echo "    cd \$PROJ_DIR && cargo build --offline && cargo nextest run --offline"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-rust-project.sh"

  # 5B.9 Offline Rust Stack Verification Script
  cat << EOF > "$SSD_ROOT/scripts/verify-rust-stack.sh"
#!/usr/bin/env bash
set -euo pipefail
echo "=== [1/4] Checking Rust Toolchains, Components & Targets ==="
rustc --version
cargo --version
rustup toolchain list
rustup component list --installed | grep -E "rust-src|rust-analyzer|clippy|rustfmt|llvm-tools|rust-docs" || true
rustup target list --installed

echo "=== [2/4] Checking Rust Systems/Infra CLIs & Linkers ==="
for tool in mold protoc cargo-nextest bacon sccache cargo-expand cargo-asm cargo-flamegraph cargo-deny cargo-audit just hyperfine bindgen cbindgen sqlx wasm-pack; do
  if command -v "\$tool" >/dev/null 2>&1; then
    echo "    [OK] \$tool -> \$(command -v "\$tool")"
  else
    echo "    [INFO] optional tool not on PATH: \$tool"
  fi
done

echo "=== [3/4] Checking Offline Vendored Crate Vault ($RUST_VENDOR_DIR) ==="
if [[ -d "$RUST_VENDOR_DIR" ]]; then
  echo "    Vendored crate directories: \$(find "$RUST_VENDOR_DIR" -mindepth 1 -maxdepth 1 -type d | wc -l)"
else
  echo "!!! ERROR: $RUST_VENDOR_DIR missing!"
  exit 1
fi

echo "=== [4/4] Offline Build & Run Test (systems-lowlevel template, --offline) ==="
TMP_RS="\$(mktemp -d /tmp/rust-offline-verify-XXXXXX)"
trap 'rm -rf "\$TMP_RS"' EXIT
"$SSD_ROOT/scripts/new-offline-rust-project.sh" systems-lowlevel "\$TMP_RS" >/dev/null
(cd "\$TMP_RS" && cargo run --offline)
echo "=== Rust Offline Verification Complete ==="
EOF
  chmod +x "$SSD_ROOT/scripts/verify-rust-stack.sh"
fi

# ==============================================================================
# STAGE 6: FULL LOCAL HASKELL TOOLCHAIN (GHCUP/GHC/CABAL/STACK/HLS) ON SSD
# ==============================================================================
if [[ "$STAGE_HASKELL_FULL" -eq 1 ]]; then
  echo ">>> [Stage 6/20] Installing full Haskell toolchain (GHCup, GHC, Cabal, Stack, HLS) & numerical libs (SSD)..."

  if [[ ! -x "$HASKELL_ROOT/.ghcup/bin/ghcup" ]]; then
    curl --proto '=https' --tlsv1.2 -sSf https://get-ghcup.haskell.org | \
      GHCUP_INSTALL_BASE_PREFIX="$HASKELL_ROOT" \
      BOOTSTRAP_HASKELL_NONINTERACTIVE=1 \
      BOOTSTRAP_HASKELL_GHC_VERSION=recommended \
      BOOTSTRAP_HASKELL_CABAL_VERSION=recommended \
      BOOTSTRAP_HASKELL_INSTALL_STACK=1 \
      BOOTSTRAP_HASKELL_INSTALL_HLS=1 \
      BOOTSTRAP_HASKELL_ADJUST_BASHRC=0 \
      sh
  fi

  ghcup --version
  ghc --version
  cabal --version
  stack --version || true
  haskell-language-server-wrapper --version || true

  cabal update

  HS_WS="$HASKELL_ROOT/num-workspace"
  mkdir -p "$HS_WS/src"

  cat << 'EOF' > "$HS_WS/offgrid-hs-numerics.cabal"
cabal-version:      3.0
name:               offgrid-hs-numerics
version:            0.2.0.0
synopsis:           Pre-cached offline Haskell exhaustive numerical & algorithmic computing workspace
build-type:         Simple

library
    exposed-modules:  LabNumerics
    hs-source-dirs:   src
    default-language: GHC2021
    ghc-options:      -O2 -Wall
    build-depends:
        -- Core & Systems Primitives
        base,
        containers,
        unordered-containers,
        bytestring,
        text,
        primitive,
        deepseq,
        hashable,
        -- Parallelism, Concurrency & Effects
        parallel,
        async,
        stm,
        mtl,
        transformers,
        -- Algorithmic Data Structures, Sorting, Priority Queues, Graphs, Search & Memoization
        vector,
        vector-algorithms,
        hashtables,
        bitvec,
        psqueues,
        pqueue,
        heaps,
        fingertree,
        dlist,
        enummapset,
        ilist,
        split,
        equivalence,
        fgl,
        algebraic-graphs,
        search-algorithms,
        MemoTrie,
        -- Categorical Abstractions, Optics & Recursion Schemes (Structured DP / Type-Safe Algorithms)
        recursion-schemes,
        microlens-platform,
        bifunctors,
        profunctors,
        comonad,
        free,
        kan-extensions,
        adjunctions,
        semigroupoids,
        semirings,
        distributive,
        -- Multidimensional Arrays, Dense Linear Algebra & Automatic Differentiation
        massiv,
        hmatrix,
        hmatrix-gsl,
        hmatrix-special,
        linear,
        ad,
        -- Numerical Analysis, Special Functions, Precision, Interval/Log Arithmetic, Number Theory & Combinatorics
        scientific,
        log-domain,
        intervals,
        ieee754,
        erf,
        math-functions,
        integration,
        arithmoi,
        primes,
        exact-combinatorics,
        -- Probability, Statistics & Fast PRNGs
        statistics,
        mwc-random,
        random,
        -- Symbolic Verification & SMT Solvers (Z3 / CVC5 via SBV)
        sbv,
        -- Serialization, Property Testing & Time/Allocation Benchmarking
        aeson,
        cassava,
        QuickCheck,
        hedgehog,
        tasty,
        tasty-quickcheck,
        tasty-hedgehog,
        tasty-hunit,
        criterion,
        tasty-bench,
        weigh,
        -- GPU Graphics, OpenGL, Windowing, Color & Image I/O
        OpenGL,
        OpenGLRaw,
        gl,
        GLUT,
        GLFW-b,
        sdl2,
        JuicyPixels,
        colour,
        -- Terminal UI & Instant CLI Plotting (Live SSH/tmux Dashboards)
        brick,
        vty,
        granite,
        gnuplot,
        matplotlib,
        -- Local Web Frontends, Live Streaming & HTML/WebSockets (Haskell <-> Browser / Three.js)
        warp,
        wai,
        wai-websockets,
        websockets,
        scotty,
        lucid2,
        blaze-html
EOF

  cat << 'EOF' > "$HS_WS/cabal.project"
packages: .
optimization: 2
EOF

  cat << 'EOF' > "$HS_WS/src/LabNumerics.hs"
module LabNumerics (sanityCheck) where

import Algorithm.Search qualified as Search
import Control.Monad.ST (runST)
import Data.Vector.Algorithms.Intro qualified as VIntro
import Data.Vector.Unboxed qualified as VU
import Numeric.AD qualified as AD
import Data.Colour.SRGB (sRGB)
import Graphics.Rendering.OpenGL qualified as GL
import Numeric.LinearAlgebra qualified as LA
import Numeric.Log qualified as Log
import Statistics.Sample qualified as Stats

sanityCheck :: (Double, Double, Double, Maybe (Int, [Int]), [Int], Double)
sanityCheck =
  let m = (2 LA.>< 2) [4.0, 1.0, 1.0, 3.0 :: Double]
      detM = LA.det m
      df = AD.diff (\x -> x * x + sin x) (1.0 :: Double)
      mu = Stats.mean (VU.fromList [1.0, 2.0, 3.0, 4.0])
      shortest = Search.dijkstra (\n -> [n + 1, n * 2]) (\_ _ -> (1 :: Int)) (== 10) 1
      sorted = VU.toList $ runST $ do
        mv <- VU.thaw (VU.fromList [5, 1, 4, 2, 3 :: Int])
        VIntro.sort mv
        VU.unsafeFreeze mv
      logSum = Log.ln (Log.Exp 0.0 + Log.Exp 0.0)
      _sampleColor = sRGB (0.2 :: Double) 0.6 0.9
      _sampleVertex = GL.Vertex3 (0.0 :: GL.GLfloat) 0.0 0.0
  in (detM, df, mu, shortest, sorted, logSum)
EOF

  (
    cd "$HS_WS"
    cabal freeze
    cabal build --only-dependencies
    cabal build
  )

  # Extended Haskell Scientific, Optimization, Tensor/AD, Geometry, FFT & C-FFI Packages
  # Installed individually into $CABAL_DIR offline cache so any single lagging GHC bound never blocks the core build
  EXTENDED_HS_PKGS=(
    # Extended Numerical, Optimization, Tensor AD & C++ FFI
    hmatrix-glpk
    sparse-linear-algebra
    orthotope
    horde-ad
    backprop
    monad-bayes
    fft
    carray
    repa
    matrix
    exact-real
    linear-programming
    union-find
    data-memocombinators
    lrucache
    bloomfilter
    lens
    optics
    inline-c
    inline-c-cpp
    ghc-typelits-natnormalise
    ghc-typelits-knownnat
    mwc-probability
    massiv-io
    # GPU 3D/2D Real-Time Visualization & Immediate-Mode Scientific UI (Dear ImGui 3.0 + ImPlot + ImNodes + Vulkan)
    dear-imgui
    dear-imgui-raw
    dear-imgui-raw-implot
    dear-imgui-raw-imnodes
    dear-imgui-impl-opengl3
    dear-imgui-impl-glfw
    dear-imgui-impl-sdl2
    dear-imgui-impl-vulkan
    vulkan
    vulkan-utils
    VulkanMemoryAllocator
    gloss
    h-raylib
    sdl2-gfx
    sdl2-ttf
    sdl2-image
    # 2D Plotting, Vector Diagrams, Rasterization, Graphviz & Math Animation
    Chart
    Chart-diagrams
    Chart-cairo
    diagrams-lib
    diagrams-svg
    diagrams-cairo
    Rasterific
    svg-builder
    graphviz
    reanimate
    hvega
    # Native Desktop GUIs & Reactive/Type-Safe Web Frontends
    monomer
    gi-gtk
    hyperbole
    threepenny-gui
    servant-server
    clay
    miso
  )
  for extra_hs in "${EXTENDED_HS_PKGS[@]}"; do
    cabal install --lib --package-env="$HS_WS/.ghc.env.extras" "$extra_hs" 2>/dev/null || \
      cabal install --lib --allow-newer=base --package-env="$HS_WS/.ghc.env.extras" "$extra_hs" 2>/dev/null || \
      echo "    [INFO] Optional Haskell package skipped on current GHC: $extra_hs"
  done

  # Clone Cutting-Edge Haskell Numerical, AD, Array, Geometry & PPL Reference Repositories (SSD)
  cd "$HASKELL_ROOT/repos"
  HS_REPOS=(
    # Numerical, AD, Array, Geometry, PPL & Graphs
    "https://github.com/Mikolaj/horde-ad.git"
    "https://github.com/haskell-numerics/hmatrix.git"
    "https://github.com/lehins/massiv.git"
    "https://github.com/noinia/hgeometry.git"
    "https://github.com/tweag/monad-bayes.git"
    "https://github.com/AccelerateHS/accelerate.git"
    "https://github.com/snowleopard/alga.git"
    # GPU Graphics (Dear ImGui 3.0 + ImPlot + ImNodes, Vulkan), Native GUI, TUI, Animation & Web Frontend
    "https://github.com/haskell-game/dear-imgui.hs.git"
    "https://github.com/expipiplus1/vulkan.git"
    "https://github.com/fjvallarino/monomer.git"
    "https://github.com/jtdaugherty/brick.git"
    "https://github.com/seanhess/hyperbole.git"
    "https://github.com/reanimate/reanimate.git"
  )
  for url in "${HS_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 --recurse-submodules --shallow-submodules "$url" "$name" || true
  done

  # Pre-build dear-imgui.hs (v3.0: Dear ImGui + ImPlot + ImNodes + OpenGL3/GLFW/SDL2/Vulkan backends)
  # directly from its local repo w/ C++ submodules so it is 100% compiled & cached in $CABAL_DIR offline!
  if [[ -d "$HASKELL_ROOT/repos/dear-imgui.hs" ]]; then
    echo "    Pre-building dear-imgui.hs (OpenGL3 + GLFW + SDL2 + ImPlot + ImNodes) into offline Cabal store..."
    (
      cd "$HASKELL_ROOT/repos/dear-imgui.hs"
      git submodule update --init --recursive --depth 1 || true
      cabal build all --allow-newer=base || echo "    [WARN] Partial build in dear-imgui.hs — check flags for current GHC."
    )
  fi

  # 6B. Build Pre-Cached, Frozen Offline OpenGL 3.3 Core + GLFW-b Experiment Visualizer Template
  #     Compiles a real interactive 3D GPU field/point-cloud visualizer (60 FPS orbit camera,
  #     GLSL shaders, pause/step/reset, PNG frame capture via JuicyPixels) and freezes its plan!
  HS_GL_TPL="$HASKELL_ROOT/gl-viz-template"
  mkdir -p "$HS_GL_TPL/app"

  cat << 'EOF' > "$HS_GL_TPL/offgrid-hs-gl-viz.cabal"
cabal-version:      3.0
name:               offgrid-hs-gl-viz
version:            0.1.0.0
synopsis:           Offline Haskell OpenGL 3.3 Core + GLFW-b Real-Time Experiment Visualizer
build-type:         Simple

executable hs-gl-viz
    main-is:          Main.hs
    hs-source-dirs:   app
    default-language: GHC2021
    ghc-options:      -O2 -threaded -rtsopts -with-rtsopts=-N -Wall
    build-depends:
        base,
        bytestring,
        vector,
        linear,
        OpenGL,
        GLFW-b,
        JuicyPixels,
        colour,
        massiv,
        hmatrix
EOF

  cat << 'EOF' > "$HS_GL_TPL/cabal.project"
packages: .
optimization: 2
EOF

  cat << 'EOF' > "$HS_GL_TPL/app/Main.hs"
{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Codec.Picture (DynamicImage (ImageRGB8), Image (..), PixelRGB8, savePngImage)
import Control.Monad (unless, when)
import Data.ByteString.Char8 qualified as BS
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.Vector.Storable qualified as VS
import Data.Word (Word8)
import Foreign.Marshal.Array (allocaArray)
import Foreign.Ptr (Ptr, nullPtr, plusPtr)
import Foreign.Storable (peekByteOff, sizeOf)
import Graphics.Rendering.OpenGL (($=))
import Graphics.Rendering.OpenGL qualified as GL
import Graphics.UI.GLFW qualified as GLFW
import Linear (M44, V3 (..), V4 (..), (!*!), lookAt, perspective)
import System.Exit (exitFailure)

data CamState = CamState
  { camYaw   :: !Float
  , camPitch :: !Float
  , camDist  :: !Float
  , simTime  :: !Float
  , paused   :: !Bool
  , frameIdx :: !Int
  }

vertShaderSrc :: BS.ByteString
vertShaderSrc = BS.unlines
  [ "#version 330 core"
  , "layout (location = 0) in vec3 aPos;"
  , "layout (location = 1) in vec3 aCol;"
  , "uniform mat4 uMVP;"
  , "out vec3 vCol;"
  , "void main() {"
  , "  gl_Position = uMVP * vec4(aPos, 1.0);"
  , "  gl_PointSize = 4.5;"
  , "  vCol = aCol;"
  , "}"
  ]

fragShaderSrc :: BS.ByteString
fragShaderSrc = BS.unlines
  [ "#version 330 core"
  , "in vec3 vCol;"
  , "out vec4 FragColor;"
  , "void main() {"
  , "  vec2 c = gl_PointCoord - vec2(0.5);"
  , "  if (dot(c, c) > 0.25) discard;"
  , "  FragColor = vec4(vCol, 1.0);"
  , "}"
  ]

compileShader :: GL.ShaderType -> BS.ByteString -> IO GL.Shader
compileShader stype shaderSrc = do
  sh <- GL.createShader stype
  GL.shaderSourceBS sh $= shaderSrc
  GL.compileShader sh
  ok <- GL.get (GL.compileStatus sh)
  unless ok $ do
    err <- GL.get (GL.shaderInfoLog sh)
    putStrLn ("Shader compile error: " <> err)
    exitFailure
  pure sh

buildProgram :: IO GL.Program
buildProgram = do
  vs <- compileShader GL.VertexShader vertShaderSrc
  fs <- compileShader GL.FragmentShader fragShaderSrc
  prog <- GL.createProgram
  GL.attachShader prog vs
  GL.attachShader prog fs
  GL.linkProgram prog
  ok <- GL.get (GL.linkStatus prog)
  unless ok $ do
    err <- GL.get (GL.programInfoLog prog)
    putStrLn ("Program link error: " <> err)
    exitFailure
  GL.deleteObjectName vs
  GL.deleteObjectName fs
  pure prog

-- | Generate interleaved [x, y, z, r, g, b] vertices for an evolving 3D experiment field.
--   Replace this function with your live simulation, optimization trajectory, or PDE state.
sampleField :: Int -> Float -> VS.Vector GL.GLfloat
sampleField n t = VS.generate (n * n * 6) $ \k ->
  let idx  = k `div` 6
      comp = k `mod` 6
      ix   = idx `mod` n
      iz   = idx `div` n
      half = fromIntegral (n - 1) / 2.0
      x    = (fromIntegral ix - half) * (6.0 / fromIntegral n)
      z    = (fromIntegral iz - half) * (6.0 / fromIntegral n)
      r2   = x * x + z * z
      y    = sin (sqrt r2 * 2.2 - t * 2.0) * exp (-0.12 * r2) * 1.4
      u    = max 0.0 (min 1.0 ((y + 1.0) * 0.5))
  in case comp of
       0 -> x
       1 -> y
       2 -> z
       3 -> 0.15 + 0.85 * u
       4 -> 0.45 + 0.40 * (1.0 - abs (2.0 * u - 1.0))
       _ -> 0.95 - 0.70 * u

m44ToRowMajorList :: M44 Float -> [GL.GLfloat]
m44ToRowMajorList (V4 (V4 a b c d) (V4 e f g h) (V4 i j k l) (V4 m n o p)) =
  [a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p]

exportFramePng :: Int -> Int -> FilePath -> IO ()
exportFramePng w h outPath = do
  let nBytes = w * h * 3
  pixels <- allocaArray nBytes $ \(ptr :: Ptr GL.GLubyte) -> do
    GL.rowAlignment GL.Pack $= 1
    GL.readPixels
      (GL.Position 0 0)
      (GL.Size (fromIntegral w) (fromIntegral h))
      (GL.PixelData GL.RGB GL.UnsignedByte ptr)
    VS.generateM nBytes $ \i -> do
      let px = i `div` 3
          ch = i `mod` 3
          x  = px `mod` w
          y  = (h - 1) - (px `div` w)
      peekByteOff ptr ((y * w + x) * 3 + ch) :: IO Word8
  savePngImage outPath (ImageRGB8 (Image w h pixels :: Image PixelRGB8))
  putStrLn ("Saved PNG frame -> " <> outPath)

main :: IO ()
main = do
  ok <- GLFW.init
  unless ok $ do
    putStrLn "Failed to initialize GLFW (ensure DISPLAY or WAYLAND_DISPLAY is active)."
    exitFailure

  GLFW.defaultWindowHints
  GLFW.windowHint (GLFW.WindowHint'ContextVersionMajor 3)
  GLFW.windowHint (GLFW.WindowHint'ContextVersionMinor 3)
  GLFW.windowHint (GLFW.WindowHint'OpenGLProfile GLFW.OpenGLProfile'Core)
  GLFW.windowHint (GLFW.WindowHint'OpenGLForwardCompat True)

  mWin <- GLFW.createWindow 1280 720 "Off-Grid Haskell OpenGL 3.3 Experiment Visualizer" Nothing Nothing
  win <- case mWin of
    Nothing -> GLFW.terminate >> putStrLn "Failed to create OpenGL 3.3 window." >> exitFailure
    Just w  -> pure w

  GLFW.makeContextCurrent (Just win)
  GLFW.swapInterval 1

  prog <- buildProgram
  mvpLoc <- GL.get (GL.uniformLocation prog "uMVP")

  vao <- GL.genObjectName
  vbo <- GL.genObjectName
  GL.bindVertexArrayObject $= Just vao
  GL.bindBuffer GL.ArrayBuffer $= Just vbo

  let stride = fromIntegral (6 * sizeOf (0 :: GL.GLfloat))
      off0   = nullPtr :: Ptr GL.GLfloat
      off3   = plusPtr nullPtr (3 * sizeOf (0 :: GL.GLfloat)) :: Ptr GL.GLfloat

  GL.vertexAttribPointer (GL.AttribLocation 0) $= (GL.ToFloat, GL.VertexArrayDescriptor 3 GL.Float stride off0)
  GL.vertexAttribArray (GL.AttribLocation 0) $= GL.Enabled
  GL.vertexAttribPointer (GL.AttribLocation 1) $= (GL.ToFloat, GL.VertexArrayDescriptor 3 GL.Float stride off3)
  GL.vertexAttribArray (GL.AttribLocation 1) $= GL.Enabled

  GL.depthFunc $= Just GL.Less
  GL.vertexProgramPointSize $= GL.Enabled
  GL.clearColor $= GL.Color4 0.02 0.04 0.09 1.0

  stateRef <- newIORef (CamState 0.65 0.55 8.0 0.0 False 0)

  GLFW.setKeyCallback win $ Just $ \_ key _ keyState _ -> do
    when (key == GLFW.Key'Space && keyState == GLFW.KeyState'Pressed) $
      modifyIORef' stateRef (\st -> st { paused = not (paused st) })
    when (key == GLFW.Key'R && keyState == GLFW.KeyState'Pressed) $
      modifyIORef' stateRef (\st -> st { camYaw = 0.65, camPitch = 0.55, camDist = 8.0, simTime = 0.0 })

  putStrLn "Controls: Arrows = Orbit | W/S = Zoom | Space = Pause/Resume | R = Reset | P = Save PNG | Esc = Quit"

  let gridN = 96
  loop win prog mvpLoc vao vbo stateRef gridN

  GLFW.destroyWindow win
  GLFW.terminate

loop
  :: GLFW.Window
  -> GL.Program
  -> GL.UniformLocation
  -> GL.VertexArrayObject
  -> GL.BufferObject
  -> IORef CamState
  -> Int
  -> IO ()
loop win prog mvpLoc vao vbo stateRef gridN = do
  shouldClose <- GLFW.windowShouldClose win
  esc <- GLFW.getKey win GLFW.Key'Escape
  unless (shouldClose || esc == GLFW.KeyState'Pressed) $ do
    GLFW.pollEvents
    kLeft  <- GLFW.getKey win GLFW.Key'Left
    kRight <- GLFW.getKey win GLFW.Key'Right
    kUp    <- GLFW.getKey win GLFW.Key'Up
    kDown  <- GLFW.getKey win GLFW.Key'Down
    kW     <- GLFW.getKey win GLFW.Key'W
    kS     <- GLFW.getKey win GLFW.Key'S
    kP     <- GLFW.getKey win GLFW.Key'P

    modifyIORef' stateRef $ \st ->
      let dyaw   = (if kRight == GLFW.KeyState'Pressed then 0.03 else 0)
                 - (if kLeft  == GLFW.KeyState'Pressed then 0.03 else 0)
          dpitch = (if kUp    == GLFW.KeyState'Pressed then 0.025 else 0)
                 - (if kDown  == GLFW.KeyState'Pressed then 0.025 else 0)
          ddist  = (if kS     == GLFW.KeyState'Pressed then 0.12 else 0)
                 - (if kW     == GLFW.KeyState'Pressed then 0.12 else 0)
      in st
           { camYaw   = camYaw st + dyaw
           , camPitch = max (-1.4) (min 1.4 (camPitch st + dpitch))
           , camDist  = max 2.0 (min 30.0 (camDist st + ddist))
           , simTime  = if paused st then simTime st else simTime st + 0.016
           , frameIdx = frameIdx st + 1
           }

    st <- readIORef stateRef
    (fbW, fbH) <- GLFW.getFramebufferSize win
    let w = max 1 fbW
        h = max 1 fbH
    GL.viewport $= (GL.Position 0 0, GL.Size (fromIntegral w) (fromIntegral h))
    GL.clear [GL.ColorBuffer, GL.DepthBuffer]

    let verts     = sampleField gridN (simTime st)
        numVerts  = VS.length verts `div` 6
        byteCount = fromIntegral (VS.length verts * sizeOf (0 :: GL.GLfloat))

    GL.bindVertexArrayObject $= Just vao
    GL.bindBuffer GL.ArrayBuffer $= Just vbo
    VS.unsafeWith verts $ \ptr ->
      GL.bufferData GL.ArrayBuffer $= (byteCount, ptr, GL.StreamDraw)

    let eye = V3
          (camDist st * cos (camPitch st) * sin (camYaw st))
          (camDist st * sin (camPitch st))
          (camDist st * cos (camPitch st) * cos (camYaw st))
        view = lookAt eye (V3 0 0 0) (V3 0 1 0)
        proj = perspective (pi / 4.0) (fromIntegral w / fromIntegral h) 0.1 100.0
        mvp  = proj !*! view

    GL.currentProgram $= Just prog
    glMat <- GL.newMatrix GL.RowMajor (m44ToRowMajorList mvp) :: IO (GL.GLmatrix GL.GLfloat)
    GL.uniform mvpLoc $= glMat
    GL.drawArrays GL.Points 0 (fromIntegral numVerts)

    when (kP == GLFW.KeyState'Pressed) $
      exportFramePng w h ("frame_" <> show (frameIdx st) <> ".png")

    GLFW.swapBuffers win
    loop win prog mvpLoc vao vbo stateRef gridN
EOF

  echo "    Freezing & compiling Haskell OpenGL 3.3 Core visualizer template ($HS_GL_TPL)..."
  (
    cd "$HS_GL_TPL"
    cabal freeze
    cabal build --only-dependencies
    cabal build
  )

  # Helper script to spawn a new offline Haskell OpenGL 3.3 Core experiment visualizer
  cat << EOF > "$SSD_ROOT/scripts/new-offline-haskell-gl-app.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_hs_gl_experiment}"
mkdir -p "\$PROJ_DIR/app"
cp "$HS_GL_TPL/offgrid-hs-gl-viz.cabal" "\$PROJ_DIR/"
cp "$HS_GL_TPL/cabal.project" "\$PROJ_DIR/"
cp "$HS_GL_TPL/cabal.project.freeze" "\$PROJ_DIR/"
cp "$HS_GL_TPL/app/Main.hs" "\$PROJ_DIR/app/"
echo ">>> Created offline Haskell OpenGL 3.3 Core visualizer at \$PROJ_DIR"
echo ">>> Build & run offline:"
echo "    cd \$PROJ_DIR && CABAL_DIR=$CABAL_DIR cabal run --offline hs-gl-viz"
echo ">>> To add Dear ImGui 3.0 + ImPlot offline, append local package paths from $HASKELL_ROOT/repos/dear-imgui.hs to cabal.project."
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-haskell-gl-app.sh"

  # Verification script for Haskell OpenGL / Vulkan / Plotting offline build & GPU context
  cat << EOF > "$SSD_ROOT/scripts/verify-haskell-viz.sh"
#!/usr/bin/env bash
set -euo pipefail
echo "=== [1/3] Checking GPU OpenGL & Vulkan Drivers ==="
if command -v glxinfo >/dev/null 2>&1 && [[ -n "\${DISPLAY:-}" ]]; then
  glxinfo -B | grep -E "OpenGL vendor|OpenGL renderer|OpenGL core profile version" || true
else
  echo "    [INFO] No DISPLAY active (SSH/headless); skipping glxinfo."
fi
command -v vulkaninfo >/dev/null 2>&1 && vulkaninfo --summary 2>/dev/null | grep -E "deviceName|apiVersion" | head -n 6 || true

echo "=== [2/3] Offline Build Test: Spawning & Compiling Fresh Haskell OpenGL App (--offline) ==="
TMP_GL="\$(mktemp -d /tmp/hs-gl-verify-XXXXXX)"
trap 'rm -rf "\$TMP_GL"' EXIT
"$SSD_ROOT/scripts/new-offline-haskell-gl-app.sh" "\$TMP_GL" >/dev/null
(cd "\$TMP_GL" && CABAL_DIR="$CABAL_DIR" cabal build --offline hs-gl-viz)
echo "    [OK] Compiled fresh Haskell OpenGL 3.3 Core executable 100% offline!"

echo "=== [3/3] Checking Dear ImGui 3.0 + ImPlot + ImNodes Local Submodules ==="
if [[ -d "$HASKELL_ROOT/repos/dear-imgui.hs" ]]; then
  ls -1 "$HASKELL_ROOT/repos/dear-imgui.hs" | grep -E "dear-imgui|cabal.project" || true
fi
echo "=== Haskell Visualization Verification Complete ==="
EOF
  chmod +x "$SSD_ROOT/scripts/verify-haskell-viz.sh"

  cat << EOF > "$SSD_ROOT/scripts/new-offline-haskell-project.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_hs_project}"
mkdir -p "\$PROJ_DIR/src"
cp "$HS_WS/offgrid-hs-numerics.cabal" "\$PROJ_DIR/"
cp "$HS_WS/cabal.project" "\$PROJ_DIR/"
cp "$HS_WS/cabal.project.freeze" "\$PROJ_DIR/"
cp "$HS_WS/src/LabNumerics.hs" "\$PROJ_DIR/src/"
echo ">>> Created offline Haskell numerical project at \$PROJ_DIR"
echo ">>> Build offline with: CABAL_DIR=$CABAL_DIR cabal build --offline"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-haskell-project.sh"
fi

# ==============================================================================
# STAGE 7: FULL JS/TS TOOLCHAIN + THREE.JS 2D/3D VISUALIZATION LAB STACK
# ==============================================================================
if [[ "$STAGE_JS_TS_THREEJS" -eq 1 ]]; then
  echo ">>> [Stage 7/20] Installing JS/TS toolchain (pnpm, TS, Biome, Vite) & offline Three.js 2D/3D lab..."

  # 7A. Verify Node.js/npm & install pnpm + JS/TS CLIs into user-owned $NPM_CONFIG_PREFIX (no sudo timeout!)
  if ! command -v node >/dev/null 2>&1 || ! command -v npm >/dev/null 2>&1; then
    echo "    Node.js/npm not found; installing Node.js ${NODE_MAJOR} LTS..."
    curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | sudo -E bash -
    sudo apt-get install -y nodejs
  fi
  mkdir -p "$NPM_CONFIG_PREFIX/bin" "$PNPM_HOME"

  # Install pnpm by itself first (never bundled with other CLIs; falls back to corepack / standalone installer)
  if ! command -v pnpm >/dev/null 2>&1; then
    npm install -g pnpm ||       (command -v corepack >/dev/null 2>&1 && corepack enable --install-directory "$PNPM_HOME" pnpm) ||       curl -fsSL https://get.pnpm.io/install.sh | ENV=/dev/null SHELL="$(command -v bash)" PNPM_HOME="$PNPM_HOME" sh -
    hash -r
  fi
  if ! command -v pnpm >/dev/null 2>&1; then
    echo "!!! ERROR: pnpm installation failed. Check 'node -v', 'npm -v', and network access."
    exit 1
  fi
  echo "    [OK] pnpm $(pnpm --version) installed at $(command -v pnpm)"

  # Install remaining global JS/TS & 3D CLIs individually so one optional package never aborts the rest
  for js_pkg in typescript tsx @biomejs/biome vite @react-three/gltfjsx http-server; do
    npm install -g "$js_pkg" || echo "    [WARN] Optional JS CLI failed/skipped: $js_pkg"
  done

  # Point pnpm's content-addressable store strictly to the 12 TB HDD
  pnpm config set store-dir "$PNPM_STORE_DIR" --global || true

  # 7B. Clone Three.js official repo locally (gives offline docs, TSL/WebGPU examples,
  #     and local Draco / KTX2 / Basis Universal WASM decoders without external CDNs!)
  cd "$JS_TS_ROOT"
  [[ -d three.js ]] || git clone --depth 1 https://github.com/mrdoob/three.js.git || true

  # 7C. Build Pre-Cached Offline Three.js + React 19 + R3F + Scientific 2D/3D Lab Template
  TPL_DIR="$JS_TS_ROOT/threejs-lab-template"
  mkdir -p "$TPL_DIR/src" "$TPL_DIR/public/decoders"

  cat << 'EOF' > "$TPL_DIR/package.json"
{
  "name": "offgrid-threejs-lab",
  "private": true,
  "version": "0.1.0",
  "type": "module",
  "scripts": {
    "dev": "vite --host 127.0.0.1 --port 5173",
    "build": "tsc -b && vite build",
    "preview": "vite preview --host 127.0.0.1 --port 4173",
    "test": "vitest run",
    "check": "biome check ."
  },
  "dependencies": {
    "three": "^0.185.0",
    "react": "^19.0.0",
    "react-dom": "^19.0.0",
    "@react-three/fiber": "^9.0.0",
    "@react-three/drei": "^10.0.0",
    "@react-three/postprocessing": "^3.0.0",
    "postprocessing": "^6.36.0",
    "@react-three/rapier": "^2.1.0",
    "three-mesh-bvh": ">=0.9.11",
    "three-bvh-csg": ">=0.0.17",
    "camera-controls": "^2.9.0",
    "troika-three-text": ">=0.52.0",
    "zustand": "^5.0.0",
    "leva": "^0.10.0",
    "tweakpane": "^4.0.5",
    "lucide-react": "^0.475.0",
    "d3": "^7.9.0",
    "plotly.js-dist-min": "^3.0.0",
    "uplot": "^1.6.31",
    "mathjs": "^14.0.0",
    "gl-matrix": "^3.4.3",
    "simplex-noise": "^4.0.3",
    "h5wasm": ">=0.8.8",
    "apache-arrow": "^18.0.0",
    "comlink": "^4.4.2"
  },
  "devDependencies": {
    "@types/three": "^0.185.0",
    "@types/react": "^19.0.0",
    "@types/react-dom": "^19.0.0",
    "@types/d3": "^7.4.3",
    "@types/plotly.js-dist-min": "^2.3.4",
    "typescript": "^5.8.0",
    "vite": "^6.2.0",
    "@vitejs/plugin-react": "^4.3.4",
    "vite-plugin-glsl": "^1.3.1",
    "tailwindcss": "^4.0.0",
    "@tailwindcss/vite": "^4.0.0",
    "vitest": "^3.0.0",
    "@biomejs/biome": "^2.0.0"
  }
}
EOF

  # Approve trusted native build scripts for pnpm 11/12 (fixes ERR_PNPM_IGNORED_BUILDS on esbuild)
  cat << 'EOF' > "$TPL_DIR/pnpm-workspace.yaml"
allowBuilds:
  esbuild: true
  '@tailwindcss/oxide': true
EOF

  cat << 'EOF' > "$TPL_DIR/tsconfig.json"
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["ES2022", "DOM", "DOM.Iterable"],
    "module": "ESNext",
    "moduleResolution": "bundler",
    "jsx": "react-jsx",
    "strict": true,
    "noEmit": true,
    "skipLibCheck": true,
    "isolatedModules": true,
    "resolveJsonModule": true,
    "types": ["vite/client"]
  },
  "include": ["src"]
}
EOF

  cat << 'EOF' > "$TPL_DIR/vite.config.ts"
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import glsl from "vite-plugin-glsl";

export default defineConfig({
  plugins: [react(), tailwindcss(), glsl()],
  server: {
    host: "127.0.0.1",
    port: 5173,
    proxy: {
      "/api": "http://127.0.0.1:8000",
      "/ws": { target: "ws://127.0.0.1:8000", ws: true }
    }
  }
});
EOF

  cat << 'EOF' > "$TPL_DIR/biome.json"
{
  "formatter": { "enabled": true, "indentStyle": "space", "indentWidth": 2 },
  "linter": { "enabled": true, "rules": { "recommended": true } },
  "files": { "ignore": ["dist/**", "public/decoders/**"] }
}
EOF

  cat << 'EOF' > "$TPL_DIR/index.html"
<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>Off-Grid 2D/3D ML Lab Visualizer</title>
  </head>
  <body class="bg-slate-950 text-slate-100 m-0 overflow-hidden">
    <div id="root"></div>
    <script type="module" src="/src/main.tsx"></script>
  </body>
</html>
EOF

  cat << 'EOF' > "$TPL_DIR/src/index.css"
@import "tailwindcss";
html, body, #root { width: 100%; height: 100%; margin: 0; padding: 0; }
EOF

  cat << 'EOF' > "$TPL_DIR/src/main.tsx"
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "./index.css";
import { App } from "./App";

const rootEl = document.getElementById("root");
if (rootEl) {
  createRoot(rootEl).render(
    <StrictMode>
      <App />
    </StrictMode>
  );
}
EOF

  cat << 'EOF' > "$TPL_DIR/src/App.tsx"
import { useMemo, useRef } from "react";
import { Canvas, useFrame } from "@react-three/fiber";
import { GizmoHelper, GizmoViewport, Grid, OrbitControls } from "@react-three/drei";
import { useControls } from "leva";
import * as THREE from "three";

function LatentLattice({ count, speed }: { count: number; speed: number }) {
  const meshRef = useRef<THREE.InstancedMesh>(null);
  const dummy = useMemo(() => new THREE.Object3D(), []);

  useFrame(({ clock }) => {
    if (!meshRef.current) return;
    const t = clock.getElapsedTime() * speed;
    let idx = 0;
    const half = (count - 1) / 2;
    for (let x = 0; x < count; x++) {
      for (let z = 0; z < count; z++) {
        const px = (x - half) * 0.45;
        const pz = (z - half) * 0.45;
        const py = Math.sin(px * 1.2 + t) * Math.cos(pz * 1.2 + t) * 0.6;
        dummy.position.set(px, py, pz);
        dummy.scale.setScalar(0.14);
        dummy.updateMatrix();
        meshRef.current.setMatrixAt(idx++, dummy.matrix);
      }
    }
    meshRef.current.instanceMatrix.needsUpdate = true;
  });

  return (
    <instancedMesh ref={meshRef} args={[undefined, undefined, count * count]}>
      <sphereGeometry args={[1, 16, 16]} />
      <meshStandardMaterial color="#38bdf8" roughness={0.25} metalness={0.4} />
    </instancedMesh>
  );
}

export function App() {
  const { gridSize, speed } = useControls("Experiment", {
    gridSize: { value: 16, min: 4, max: 40, step: 2 },
    speed: { value: 1.0, min: 0.0, max: 4.0, step: 0.1 }
  });

  return (
    <div className="w-screen h-screen">
      <Canvas camera={{ position: [5, 4, 6], fov: 45 }} dpr={[1, 2]}>
        <color attach="background" args={["#020617"]} />
        <ambientLight intensity={0.45} />
        <directionalLight position={[6, 10, 6]} intensity={1.2} />
        <LatentLattice count={gridSize} speed={speed} />
        <Grid infiniteGrid fadeDistance={25} cellColor="#1e293b" sectionColor="#334155" />
        <OrbitControls makeDefault enableDamping />
        <GizmoHelper alignment="bottom-right" margin={[72, 72]}>
          <GizmoViewport />
        </GizmoHelper>
      </Canvas>
    </div>
  );
}
EOF

  # Populate local offline Draco & Basis/KTX2 WASM decoders from installed three package
  (
    cd "$TPL_DIR"
    pnpm install --store-dir "$PNPM_STORE_DIR"
    pnpm fetch --store-dir "$PNPM_STORE_DIR"
    if [[ -d node_modules/three/examples/jsm/libs/draco ]]; then
      cp -r node_modules/three/examples/jsm/libs/draco public/decoders/
    fi
    if [[ -d node_modules/three/examples/jsm/libs/basis ]]; then
      cp -r node_modules/three/examples/jsm/libs/basis public/decoders/
    fi
    pnpm run build || echo "    [WARN] Template build had warnings — inspect $TPL_DIR."
  )

  # Helper script to spawn a brand-new offline 2D/3D Three.js lab frontend using HDD pnpm store
  cat << EOF > "$SSD_ROOT/scripts/new-offline-threejs-lab.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_3d_experiment}"
mkdir -p "\$PROJ_DIR"
rsync -a --exclude node_modules --exclude dist "$TPL_DIR/" "\$PROJ_DIR/"
cd "\$PROJ_DIR"
pnpm install --offline --frozen-lockfile --store-dir "$PNPM_STORE_DIR"
echo ">>> Created offline Three.js + TypeScript + R3F lab at \$PROJ_DIR"
echo ">>> Local Draco/KTX2 decoders included at public/decoders/ (zero CDN calls)."
echo ">>> Start dev server: cd \$PROJ_DIR && pnpm dev"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-threejs-lab.sh"
fi

# ==============================================================================
# STAGE 8: AUTONOMOUS RESEARCH AGENTS, KILO CODE CLI, & LAB TELEMETRY MCP (SSD)
# ==============================================================================
if [[ "$STAGE_AGENTS_AND_REPOS" -eq 1 ]]; then
  echo ">>> [Stage 8/20] Installing Kilo Code CLI, Research Agents, MCP servers, & Mode A/B scripts..."

  mkdir -p "$NPM_CONFIG_PREFIX/bin"
  for mcp_npm_pkg in     @kilocode/cli     @modelcontextprotocol/server-filesystem     @modelcontextprotocol/server-memory     @modelcontextprotocol/server-sequential-thinking     @modelcontextprotocol/server-sqlite; do
    npm install -g "$mcp_npm_pkg" || echo "    [WARN] Optional npm package skipped: $mcp_npm_pkg"
  done

  [[ -d "$SSD_ROOT/envs/agents" ]] || uv venv "$SSD_ROOT/envs/agents" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/agents/bin/python" \
    aider-chat \
    aideml \
    langgraph langchain-openai langchain-community \
    dspy-ai \
    autogen-agentchat "autogen-ext[openai]" \
    crewai \
    mcp fastmcp \
    openai litellm \
    mcp-server-git \
    mcp-server-motherduck \
    mcp-server-qdrant fastembed \
    qdrant-client sentence-transformers sympy z3-solver mlflow

  # Pre-cache FastEmbed ONNX model on 12 TB HDD so mcp-server-qdrant works 100% air-gapped
  "$SSD_ROOT/envs/agents/bin/python" -c \
    "from fastembed import TextEmbedding; TextEmbedding('sentence-transformers/all-MiniLM-L6-v2', cache_dir='$FASTEMBED_CACHE_PATH')" || true

  # Isolated Serena LSP Coding MCP (Python 3.13 — symbol navigation across 40+ languages)
  [[ -d "$SSD_ROOT/envs/serena-mcp" ]] || uv venv "$SSD_ROOT/envs/serena-mcp" --python 3.13
  uv pip install --python "$SSD_ROOT/envs/serena-mcp/bin/python" serena-agent || true

  # Isolated MLflow Built-In MCP Server (mlflow mcp run)
  [[ -d "$SSD_ROOT/envs/mlflow-mcp" ]] || uv venv "$SSD_ROOT/envs/mlflow-mcp" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/mlflow-mcp/bin/python" "mlflow[mcp]>=3.15" || \
    uv pip install --python "$SSD_ROOT/envs/mlflow-mcp/bin/python" "mlflow[mcp]" || true

  # Isolated Jupyter MCP Server (datalayer/jupyter-mcp-server — uses MCP SDK v2)
  [[ -d "$SSD_ROOT/envs/jupyter-mcp" ]] || uv venv "$SSD_ROOT/envs/jupyter-mcp" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/jupyter-mcp/bin/python" jupyter-mcp-server || true

  # Fortran Language Server (for VS Code fortran-lang.linter-gfortran + Serena offline)
  uv tool install --python 3.12 fortls || true

  cd "$SSD_ROOT/agents/repos"
  [[ -d autoresearch ]]    || git clone https://github.com/karpathy/autoresearch.git
  [[ -d AI-Scientist-v2 ]] || git clone https://github.com/SakanaAI/AI-Scientist-v2.git
  [[ -d aideml ]]          || git clone https://github.com/WecoAI/aideml.git
  [[ -d OpenHands ]]       || git clone https://github.com/All-Hands-AI/OpenHands.git
  [[ -d nanoGPT ]]         || git clone https://github.com/karpathy/nanoGPT.git
  [[ -d ijepa ]]           || git clone https://github.com/facebookresearch/ijepa.git
  [[ -d vjepa2 ]]          || git clone https://github.com/facebookresearch/vjepa2.git || true
  [[ -d tinygrad ]]        || git clone https://github.com/tinygrad/tinygrad.git
  [[ -d llama.cpp ]]       || git clone https://github.com/ggml-org/llama.cpp.git

  cat << 'EOF' > "$SSD_ROOT/agents/mcp_servers/lab_tools_mcp.py"
import os
import subprocess
from mcp.server.fastmcp import FastMCP
import sympy as sp

mcp = FastMCP("offgrid-lab-tools")


@mcp.tool()
def gpu_status() -> str:
    """Return live GPU utilization, VRAM, and thermals (auto-supports AMD ROCm and NVIDIA CUDA)."""
    import shutil

    vendor = os.environ.get("GPU_VENDOR", "auto").lower()
    if vendor == "nvidia" or (vendor == "auto" and shutil.which("nvidia-smi")):
        cmd = [
            "nvidia-smi",
            "--query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu",
            "--format=csv",
        ]
    elif shutil.which("rocm-smi"):
        cmd = ["rocm-smi", "--showmeminfo", "vram", "--showuse", "--showtemp"]
    elif shutil.which("nvidia-smi"):
        cmd = ["nvidia-smi"]
    else:
        return "No GPU CLI (rocm-smi / nvidia-smi) detected on PATH."
    out = subprocess.run(cmd, capture_output=True, text=True)
    return out.stdout or out.stderr


@mcp.tool()
def storage_status() -> str:
    """Return live free/used disk space for the active storage profile (dual-drive or single-disk)."""
    ssd_root = os.environ.get("SSD_ROOT", "/srv/lab")
    hdd_mount = os.environ.get("HDD_MOUNT", "/mnt/lab-hdd")
    paths = []
    for p in ("/", "/home", ssd_root, hdd_mount):
        if p and os.path.exists(p) and p not in paths:
            paths.append(p)
    out = subprocess.run(["df", "-h", *paths], capture_output=True, text=True)
    return out.stdout or out.stderr


@mcp.tool()
def sympy_verify(expression: str, operation: str = "simplify", var: str = "x") -> str:
    """Deterministically simplify, differentiate, or integrate a mathematical expression."""
    x = sp.Symbol(var)
    expr = sp.sympify(expression)
    if operation == "diff":
        return str(sp.diff(expr, x))
    if operation == "integrate":
        return str(sp.integrate(expr, x))
    return str(sp.simplify(expr))


@mcp.tool()
def run_lean_check(code: str) -> str:
    """Type-check a standalone snippet of Lean 4 code offline."""
    p = subprocess.run(["lean", "--stdin"], input=code, capture_output=True, text=True)
    return (p.stdout + "\n" + p.stderr).strip() or "OK: Verified with zero errors."


if __name__ == "__main__":
    mcp.run()
EOF

  # Custom Offline Docs MCP Server: queries local Kiwix-Serve (8088) & DevDocs (9292)
  cat << 'EOF' > "$SSD_ROOT/agents/mcp_servers/local_docs_mcp.py"
import json
import os
import re
import urllib.parse
import urllib.request
from html import unescape
from mcp.server.fastmcp import FastMCP

KIWIX_URL = os.environ.get("KIWIX_URL", "http://127.0.0.1:8088").rstrip("/")
DEVDOCS_URL = os.environ.get("DEVDOCS_URL", "http://127.0.0.1:9292").rstrip("/")

mcp = FastMCP("local-docs-mcp")


def _strip_html(raw: str, max_chars: int = 8000) -> str:
    text = re.sub(r"<(script|style)[^>]*>.*?</\1>", " ", raw, flags=re.S | re.I)
    text = re.sub(r"<[^>]+>", " ", text)
    text = re.sub(r"\s+", " ", unescape(text)).strip()
    return text[:max_chars]


@mcp.tool()
def search_kiwix(query: str, max_results: int = 8) -> str:
    """Search local offline Kiwix ZIM archives (Wikipedia, StackOverflow, Math/Stats/CS SE, ArchWiki)."""
    params = urllib.parse.urlencode({"pattern": query, "pageLength": max_results})
    url = f"{KIWIX_URL}/search?{params}"
    try:
        with urllib.request.urlopen(url, timeout=15) as resp:
            html = resp.read().decode("utf-8", errors="ignore")
        links = re.findall(r'<a[^>]+href="(/[^"]+)"[^>]*>(.*?)</a>', html, flags=re.S)
        results = []
        seen = set()
        for href, title_html in links:
            if href.startswith("/search") or href in seen:
                continue
            title = _strip_html(title_html, 200)
            if not title or len(title) < 2:
                continue
            seen.add(href)
            results.append(f"- {title} -> {href}")
            if len(results) >= max_results:
                break
        return "\n".join(results) if results else f"No Kiwix hits for '{query}'. Ensure start-local-services.sh is running."
    except Exception as exc:
        return f"Kiwix unreachable at {KIWIX_URL} ({exc}). Start it with /srv/lab/scripts/start-local-services.sh."


@mcp.tool()
def read_kiwix_page(path: str, max_chars: int = 10000) -> str:
    """Fetch and clean text from a local Kiwix article path returned by search_kiwix."""
    clean_path = "/" + path.lstrip("/")
    url = f"{KIWIX_URL}{clean_path}"
    try:
        with urllib.request.urlopen(url, timeout=15) as resp:
            html = resp.read().decode("utf-8", errors="ignore")
        return _strip_html(html, max_chars=max_chars)
    except Exception as exc:
        return f"Failed to read {url}: {exc}"


@mcp.tool()
def list_devdocs_catalog(filter_term: str = "") -> str:
    """List available offline API documentation sets hosted on local DevDocs (127.0.0.1:9292)."""
    url = f"{DEVDOCS_URL}/docs.json"
    try:
        with urllib.request.urlopen(url, timeout=10) as resp:
            docs = json.loads(resp.read().decode("utf-8", errors="ignore"))
        ft = filter_term.lower().strip()
        lines = []
        for d in docs:
            slug = d.get("slug", "")
            name = d.get("name", "")
            ver = d.get("version", "")
            if not ft or ft in slug.lower() or ft in name.lower():
                lines.append(f"- {slug}: {name} ({ver})")
        return "\n".join(lines[:60]) if lines else "No matching DevDocs entries."
    except Exception as exc:
        return f"DevDocs unreachable at {DEVDOCS_URL} ({exc}). Start it with /srv/lab/scripts/start-local-services.sh."


@mcp.tool()
def search_devdocs_index(doc_slug: str, query: str, max_results: int = 12) -> str:
    """Search symbols/entries inside a specific local DevDocs docset (e.g. 'python~3.12', 'cpp', 'rust', 'haskell~9')."""
    url = f"{DEVDOCS_URL}/docs/{doc_slug}/index.json"
    try:
        with urllib.request.urlopen(url, timeout=10) as resp:
            idx = json.loads(resp.read().decode("utf-8", errors="ignore"))
        q = query.lower().strip()
        hits = []
        for entry in idx.get("entries", []):
            name = entry.get("name", "")
            path = entry.get("path", "")
            if q in name.lower() or q in path.lower():
                hits.append(f"- {name} -> /docs/{doc_slug}/{path}.html")
                if len(hits) >= max_results:
                    break
        return "\n".join(hits) if hits else f"No matches for '{query}' in DevDocs '{doc_slug}'."
    except Exception as exc:
        return f"Failed to query {url}: {exc}"


if __name__ == "__main__":
    mcp.run()
EOF

  # Helper script to launch local offline background services (Kiwix, DevDocs, MLflow UI, Jupyter)
  cat << EOF > "$SSD_ROOT/scripts/start-local-services.sh"
#!/usr/bin/env bash
set -euo pipefail
echo ">>> Starting Off-Grid Local Services (Loopback Only: 127.0.0.1)..."

# 0. Qdrant Local Vector Database on 127.0.0.1:6333 & 6334 (concurrent multi-agent safe!)
mkdir -p "$QDRANT_STORAGE_DIR"
if docker image inspect qdrant/qdrant:latest >/dev/null 2>&1; then
  if ! docker ps --format '{{.Names}}' | grep -q "^lab-qdrant$"; then
    docker rm -f lab-qdrant >/dev/null 2>&1 || true
    docker run -d --name lab-qdrant --restart unless-stopped \
      -p 127.0.0.1:6333:6333 -p 127.0.0.1:6334:6334 \
      -v "$QDRANT_STORAGE_DIR:/qdrant/storage" \
      qdrant/qdrant:latest >/dev/null
  fi
  echo "    [OK] Qdrant DB   -> http://127.0.0.1:6333 (storage: $QDRANT_STORAGE_DIR)"
fi

# 1. Kiwix-Serve (Wikipedia, StackOverflow, Math/Stats/CS SE, ArchWiki) on 127.0.0.1:8088
if ls "$KNOWLEDGE_DIR/kiwix/"*.zim >/dev/null 2>&1; then
  docker rm -f lab-kiwix >/dev/null 2>&1 || true
  docker run -d --name lab-kiwix --restart unless-stopped \
    -p 127.0.0.1:8088:8080 \
    -v "$KNOWLEDGE_DIR/kiwix:/data:ro" \
    ghcr.io/kiwix/kiwix-serve:latest '*.zim'
  echo "    [OK] Kiwix-Serve -> http://127.0.0.1:8088"
else
  echo "    [SKIP] No .zim files found in $KNOWLEDGE_DIR/kiwix yet."
fi

# 2. DevDocs (Offline API docs for C++, Python, Rust, Haskell, etc.) on 127.0.0.1:9292
if docker image inspect ghcr.io/freecodecamp/devdocs:latest >/dev/null 2>&1; then
  docker rm -f lab-devdocs >/dev/null 2>&1 || true
  docker run -d --name lab-devdocs --restart unless-stopped \
    -p 127.0.0.1:9292:9292 \
    ghcr.io/freecodecamp/devdocs:latest
  echo "    [OK] DevDocs     -> http://127.0.0.1:9292"
fi

# 3. MLflow Local Tracking Server on 127.0.0.1:5000 (SQLite on SSD, Artifacts on 12 TB HDD)
if ! pgrep -f "mlflow server" >/dev/null 2>&1; then
  nohup "$SSD_ROOT/envs/ml-core/bin/mlflow" server \
    --host 127.0.0.1 --port 5000 \
    --backend-store-uri "sqlite:////$SSD_ROOT/workspace/mlflow.db" \
    --default-artifact-root "$ARCHIVE_DIR/experiments" \
    > "$SSD_ROOT/workspace/mlflow.log" 2>&1 &
  echo "    [OK] MLflow UI   -> http://127.0.0.1:5000"
fi

echo ">>> Optional: Start local JupyterLab for jupyter-mcp-server with:"
echo "    $ANACONDA_DIR/envs/lab-rocm-torch/bin/jupyter lab --ip=127.0.0.1 --port=8888 --no-browser --IdentityProvider.token=offgrid-lab-token"
EOF
  chmod +x "$SSD_ROOT/scripts/start-local-services.sh"

  # Mode A (64 GB Pooled) & Mode B (Split GPU Overnight) llama-server launch scripts
  cat << EOF > "$SSD_ROOT/scripts/start-llm-mode-A-64gb.sh"
#!/usr/bin/env bash
# Mode A: Pool both R9700 GPUs (64 GB VRAM) for flagship interactive coding
MODEL_FILE=\$(ls "$MODELS_DIR/gguf/"*Qwen3-Coder-Next*UD-Q4_K_XL*.gguf 2>/dev/null | head -n 1)
exec llama-server \\
  -m "\${MODEL_FILE:-$MODELS_DIR/gguf/Qwen3-Coder-Next-UD-Q4_K_XL.gguf}" \\
  --alias "qwen3-coder-next" \\
  --host 127.0.0.1 --port 8080 \\
  -ngl 999 --split-mode layer \\
  --ctx-size 131072 --flash-attn on \\
  --temp 1.0 --top-p 0.95 --min-p 0.01 --top-k 40 \\
  --jinja --metrics
EOF

  cat << EOF > "$SSD_ROOT/scripts/start-llm-mode-B-overnight.sh"
#!/usr/bin/env bash
# Mode B: Pin LLM agent to GPU 0 (32 GB), leaving GPU 1 (32 GB) 100% free for training!
export ${GPU_VISIBLE_VAR}=0
MODEL_FILE=\$(ls "$MODELS_DIR/gguf/"*32b*.gguf "$MODELS_DIR/gguf/nemochonk-95b/"*UD-IQ2_XXS*.gguf 2>/dev/null | head -n 1)
exec llama-server \\
  -m "\${MODEL_FILE:-$MODELS_DIR/gguf/fast-research-32b-Q4_K_M.gguf}" \\
  --alias "fast-research-32b" \\
  --host 127.0.0.1 --port 8080 \\
  -ngl 999 --ctx-size 65536 --flash-attn on \\
  --jinja --metrics
EOF

  # Helper to temporarily stage an active dataset from 12 TB HDD -> fast 2 TB SSD scratch
  cat << EOF > "$SSD_ROOT/scripts/stage-dataset-to-ssd.sh"
#!/usr/bin/env bash
set -euo pipefail
REL_PATH="\${1:?Usage: \$0 <relative_path_under_datasets> (e.g. 01_proto/fineweb-edu-10BT)}"
SRC="$DATASETS_DIR/\$REL_PATH"
DST="$SSD_ROOT/scratch-ssd/\$REL_PATH"
if [[ ! -e "\$SRC" ]]; then
  echo "!!! Source dataset not found on HDD: \$SRC"
  exit 1
fi
mkdir -p "\$(dirname "\$DST")"
echo ">>> Staging \$SRC (HDD) -> \$DST (2 TB SSD scratch)..."
rsync -ah --info=progress2 "\$SRC" "\$(dirname "\$DST")/"
echo ">>> Done! Remember to delete from $SSD_ROOT/scratch-ssd when finished."
EOF
  # Helper to build llama.cpp natively for the detected GPU backend (AMD ROCm/HIP, NVIDIA CUDA, or CPU)
  cat << EOF > "$SSD_ROOT/scripts/build-llama-cpp-gpu.sh"
#!/usr/bin/env bash
set -euo pipefail
# Builds llama.cpp for detected GPU backend: GPU_VENDOR=$GPU_VENDOR ($GPU_NAME)
cd "$SSD_ROOT/agents/repos/llama.cpp"
GPU_VENDOR="\${GPU_VENDOR:-$GPU_VENDOR}"
AMD_GFX_TARGET="\${AMD_GFX_TARGET:-$AMD_GFX_TARGET}"

if [[ "\$GPU_VENDOR" == "nvidia" ]]; then
  BUILD_DIR="build-cuda"
  cmake -S . -B "\$BUILD_DIR" \\
    -DGGML_CUDA=ON \\
    -DCMAKE_BUILD_TYPE=Release \\
    -DLLAMA_CURL=OFF
elif [[ "\$GPU_VENDOR" == "amd" ]]; then
  BUILD_DIR="build-rocm"
  HIPCXX="\$(hipconfig -l)/clang" HIP_PATH="\$(hipconfig -R)" \\
  cmake -S . -B "\$BUILD_DIR" \\
    -DGGML_HIP=ON \\
    -DAMDGPU_TARGETS="\${AMD_GFX_TARGET:-gfx1201}" \\
    -DCMAKE_BUILD_TYPE=Release \\
    -DLLAMA_CURL=OFF
else
  BUILD_DIR="build-cpu"
  cmake -S . -B "\$BUILD_DIR" \\
    -DCMAKE_BUILD_TYPE=Release \\
    -DLLAMA_CURL=OFF
fi

cmake --build "\$BUILD_DIR" --config Release -j "\$(nproc)" --target llama-server llama-cli
sudo ln -sf "$SSD_ROOT/agents/repos/llama.cpp/\$BUILD_DIR/bin/llama-server" /usr/local/bin/llama-server
sudo ln -sf "$SSD_ROOT/agents/repos/llama.cpp/\$BUILD_DIR/bin/llama-cli" /usr/local/bin/llama-cli
echo ">>> Built & linked llama-server (\$GPU_VENDOR / \$BUILD_DIR) -> /usr/local/bin/llama-server"
llama-server --version || true
EOF
  chmod +x "$SSD_ROOT/scripts/start-llm-"*.sh "$SSD_ROOT/scripts/stage-dataset-to-ssd.sh" "$SSD_ROOT/scripts/build-llama-cpp-gpu.sh"
  ln -sfn "$SSD_ROOT/scripts/build-llama-cpp-gpu.sh" "$SSD_ROOT/scripts/build-llama-cpp-rocm.sh"
fi

# ==============================================================================
# STAGE 9: LOCAL GGUF MODELS (HOT TIER SSD BY DEFAULT FOR FAST VRAM LOADING)
# ==============================================================================
if [[ "$STAGE_LOCAL_MODELS" -eq 1 ]]; then
  echo ">>> [Stage 9/20] Downloading GGUF agent models -> $MODELS_DIR (cache on HDD)..."
  # shellcheck disable=SC1091
  source "$SSD_ROOT/envs/ml-core/bin/activate"
  export HF_HUB_ENABLE_HF_TRANSFER=1
  export TMPDIR="$BULK_TMPDIR"

  # 9A. Mistral 5 Nano — NemoChonk 95B Unsloth Dynamic GGUFs (Profiles A & B)
  # Profile A (Full-Speed 64 GB Dual-R9700 VRAM, zero LLM CPU offload): UD-Q4_K_XL (~53.4 GB)
  hf download unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF \
    --include "UD-Q4_K_XL/*" \
    --local-dir "$MODELS_DIR/gguf/nemochonk-95b"

  # Profile B (Lossless MXFP4 + BF16 non-experts + Vision + MTP + Light 96 GB RAM Offload): UD-Q8_K_XL (~58.0 GB)
  hf download unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF \
    --include "UD-Q8_K_XL/*" "mmproj-BF16.gguf" "mtp/*" "*mtp*Q8_0*" \
    --local-dir "$MODELS_DIR/gguf/nemochonk-95b"

  # 8B. Flagship 64GB Coding & Deep Reasoning GGUFs
  hf download unsloth/Qwen3-Coder-Next-GGUF \
    --include "*UD-Q4_K_XL*" \
    --local-dir "$MODELS_DIR/gguf" || true

  hf download bartowski/DeepSeek-R1-Distill-Llama-70B-GGUF \
    --include "*Q4_K_M*" \
    --local-dir "$MODELS_DIR/gguf" || true

  # 8C. Embeddings & Reranker for Offline Research Library / Code RAG
  hf download BAAI/bge-m3 --local-dir "$MODELS_DIR/embeddings/bge-m3"
  hf download BAAI/bge-reranker-v2-m3 --local-dir "$MODELS_DIR/embeddings/bge-reranker-v2-m3"

  # 8D. Small Pretrained Baselines for Differential Benchmarking
  hf download openai-community/gpt2 --local-dir "$MODELS_DIR/baselines/gpt2"
  hf download state-spaces/mamba-130m-hf --local-dir "$MODELS_DIR/baselines/mamba-130m"

  deactivate

  # Profile A: 100% Dual-R9700 64 GB VRAM (UD-Q4_K_XL, Zero LLM Offload, Fastest Daily Driver)
  cat << EOF > "$SSD_ROOT/scripts/start-nemochonk-profile-A-vram.sh"
#!/usr/bin/env bash
set -euo pipefail
# Profile A: Dual-R9700 (64 GB VRAM) — NemoChonk 95B UD-Q4_K_XL (53.4 GB) 100% in VRAM
# All RAG/Qdrant/bge-m3/Lean/MCP workloads stay strictly on CPU + 96 GB RAM (0 GB VRAM).
# Usage: ./start-nemochonk-profile-A-vram.sh [high|max|low] [ctx_size]
EFFORT="\${1:-high}"
CTX_SIZE="\${2:-131072}"
MODEL_SHARD=\$(ls "$MODELS_DIR/gguf/nemochonk-95b/UD-Q4_K_XL/"*00001-of-*.gguf 2>/dev/null | head -n 1)

if [[ -z "\$MODEL_SHARD" ]]; then
  echo "!!! UD-Q4_K_XL shard not found under $MODELS_DIR/gguf/nemochonk-95b/UD-Q4_K_XL/"
  exit 1
fi

LLAMA_LOG="$ARCHIVE_DIR/rollouts/llama-server.log"
mkdir -p "\$(dirname "\$LLAMA_LOG")"
echo ">>> Starting NemoChonk 95B Profile A (effort=\$EFFORT, ctx=\$CTX_SIZE) | log: \$LLAMA_LOG"
exec llama-server \\
  -m "\$MODEL_SHARD" \\
  --alias "nemochonk-95b-profile-a" \\
  --host 127.0.0.1 --port 8080 \\
  -ngl 999 --split-mode layer \\
  --ctx-size "\$CTX_SIZE" --no-mmproj --flash-attn on \\
  -ctk q8_0 -ctv q8_0 \\
  --temp 1.0 --top-p 1.0 --top-k 0 --min-p 0.005 \\
  --chat-template-kwargs "{\\"reasoning_effort\\":\\"\$EFFORT\\"}" \\
  --log-file "\$LLAMA_LOG" --log-timestamps --log-colors on -lv "\${LLAMA_LOG_VERBOSITY:-4}" \\
  --jinja --metrics
EOF

  # Profile B: Lossless 8-Bit (UD-Q8_K_XL, 58 GB) + Vision (mmproj-BF16) + Light 96 GB RAM MoE Offload
  cat << EOF > "$SSD_ROOT/scripts/start-nemochonk-profile-B-q8-offload.sh"
#!/usr/bin/env bash
set -euo pipefail
# Profile B: Dual-R9700 (64 GB VRAM) + 96 GB System RAM — Lossless UD-Q8_K_XL + Vision (mmproj-BF16)
# Keeps attention, shared experts, vision encoder, and 131K+ KV cache on GPU while spilling
# only N_CPU_MOE layers of routed experts (~12-18 GB) to system RAM.
# Usage: ./start-nemochonk-profile-B-q8-offload.sh [high|max|low] [n_cpu_moe] [ctx_size]
EFFORT="\${1:-high}"
N_CPU_MOE="\${2:-${PROFILE_B_N_CPU_MOE}}"
CTX_SIZE="\${3:-131072}"
MODEL_SHARD=\$(ls "$MODELS_DIR/gguf/nemochonk-95b/UD-Q8_K_XL/"*00001-of-*.gguf 2>/dev/null | head -n 1)
MMPROJ_FILE="$MODELS_DIR/gguf/nemochonk-95b/mmproj-BF16.gguf"

if [[ -z "\$MODEL_SHARD" ]]; then
  echo "!!! UD-Q8_K_XL shard not found under $MODELS_DIR/gguf/nemochonk-95b/UD-Q8_K_XL/"
  exit 1
fi

# Detect physical CPU cores (avoid hyperthread contention on CPU MoE matmuls)
PHYS_CORES=\$(lscpu -p=CORE,SOCKET 2>/dev/null | grep -v '^#' | sort -u | wc -l || nproc)
THREADS=\$(( PHYS_CORES > 2 ? PHYS_CORES - 1 : PHYS_CORES ))

MMPROJ_ARGS=()
if [[ -f "\$MMPROJ_FILE" && "\${DISABLE_VISION:-0}" -ne 1 ]]; then
  MMPROJ_ARGS=(--mmproj "\$MMPROJ_FILE")
else
  MMPROJ_ARGS=(--no-mmproj)
fi

LLAMA_LOG="$ARCHIVE_DIR/rollouts/llama-server.log"
mkdir -p "\$(dirname "\$LLAMA_LOG")"
echo ">>> Starting NemoChonk 95B Profile B (effort=\$EFFORT, n_cpu_moe=\$N_CPU_MOE, ctx=\$CTX_SIZE) | log: \$LLAMA_LOG"
exec llama-server \\
  -m "\$MODEL_SHARD" \\
  "\${MMPROJ_ARGS[@]}" \\
  --alias "nemochonk-95b-profile-b" \\
  --host 127.0.0.1 --port 8080 \\
  -ngl 999 --split-mode layer \\
  --n-cpu-moe "\$N_CPU_MOE" -t "\$THREADS" \\
  --ctx-size "\$CTX_SIZE" --flash-attn on \\
  -ctk q8_0 -ctv q8_0 \\
  --temp 1.0 --top-p 1.0 --top-k 0 --min-p 0.005 \\
  --chat-template-kwargs "{\\"reasoning_effort\\":\\"\$EFFORT\\"}" \\
  --log-file "\$LLAMA_LOG" --log-timestamps --log-colors on -lv "\${LLAMA_LOG_VERBOSITY:-4}" \\
  --jinja --metrics
EOF

  # Backward-compatible convenience symlink pointing to Profile A
  ln -sfn "$SSD_ROOT/scripts/start-nemochonk-profile-A-vram.sh" "$SSD_ROOT/scripts/start-nemochonk-95b-lean.sh"
  chmod +x "$SSD_ROOT/scripts/start-nemochonk-"*.sh
fi

# ==============================================================================
# STAGE 10: LEAN 4 (ELAN, ZIPPERPOSITION) & UNIFIED MASTER WORKSPACE ON SSD
# ==============================================================================
if [[ "$STAGE_LEAN_SOLVERS_AND_WORKSPACE" -eq 1 ]]; then
  echo ">>> [Stage 10/20] Installing elan ($ELAN_HOME), Zipperposition, & Master Lean 4 Workspace (SSD)..."

  if [[ ! -x "$ELAN_HOME/bin/elan" ]]; then
    curl -sSf https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh \
      | ELAN_HOME="$ELAN_HOME" sh -s -- -y --no-modify-path
  fi

  if ! command -v zipperposition >/dev/null 2>&1; then
    opam init --bare --disable-sandboxing -y || true
    opam switch create lean-atp 4.14.2 -y || opam switch set lean-atp || true
    eval "$(opam env --switch=lean-atp)"
    opam install -y zipperposition || echo "!!! Install zipperposition manually if opam package lags."
  fi

  cd "$LEAN_ROOT/master-workspace"

  # Clear any broken partial manifest/packages from an earlier failed attempt before re-solving
  if [[ ! -f "$LEAN_ROOT/master-workspace/.lab_ready" ]]; then
    rm -rf "$LEAN_ROOT/master-workspace/.lake" "$LEAN_ROOT/master-workspace/lake-manifest.json"
  fi

  # Synchronize Master Workspace to the latest STABLE Lean 4 release shared by both `repl` and `mathlib4`
  # (avoids mathlib4/master -rc drift breaking `repl`, and keeps `cslib`/`leancert`/`duper`/`lean-smt`
  # isolated in Stage 11 Tier-1 vaults so their own older mathlib pins never cause Lake transitive conflicts!)
  REPL_TC="$(curl -fsSL https://raw.githubusercontent.com/leanprover-community/repl/master/lean-toolchain 2>/dev/null | tr -d '[:space:]' || true)"
  REPL_TAG="${REPL_TC##*:}"
  if [[ -n "$REPL_TAG" ]] && git ls-remote --exit-code --tags https://github.com/leanprover-community/mathlib4.git "refs/tags/$REPL_TAG" >/dev/null 2>&1; then
    printf '%s\n' "$REPL_TC" > "$LEAN_ROOT/master-workspace/lean-toolchain"
    MATHLIB_REV="$REPL_TAG"
    echo "    Matched stable Lean 4 + Mathlib4 + REPL release: $REPL_TC (tag $MATHLIB_REV)"
  else
    curl -fsSL https://raw.githubusercontent.com/leanprover-community/mathlib4/master/lean-toolchain \
      -o "$LEAN_ROOT/master-workspace/lean-toolchain"
    MATHLIB_REV="master"
    echo "    Using mathlib4/master toolchain: $(cat "$LEAN_ROOT/master-workspace/lean-toolchain")"
  fi

  PINNED_TC="$(cat "$LEAN_ROOT/master-workspace/lean-toolchain")"
  echo "    Pinned Master Lean Toolchain: $PINNED_TC"
  elan toolchain install "$PINNED_TC"
  elan default "$PINNED_TC"

  # Put `mathlib` LAST in lakefile.toml (Lake/Mathlib best practice); `REPL` has zero external dependencies.
  # Packages that pin separate Lean/Mathlib versions (cslib, leancert, duper, lean-smt) are built in Stage 11.
  cat << EOF > "$LEAN_ROOT/master-workspace/lakefile.toml"
name = "OffGridMathLab"
version = "0.1.0"
defaultTargets = ["OffGridMathLab"]

[[lean_lib]]
name = "OffGridMathLab"

[[require]]
name = "REPL"
git = "https://github.com/leanprover-community/repl.git"
rev = "master"

[[require]]
name = "mathlib"
scope = "leanprover-community"
rev = "$MATHLIB_REV"
EOF

  mkdir -p "$LEAN_ROOT/master-workspace/OffGridMathLab"
  cat << 'EOF' > "$LEAN_ROOT/master-workspace/OffGridMathLab.lean"
import Mathlib
import Plausible
-- Standalone Tier-1 prebuilt Lean 4 toolkits (cslib, leancert, duper, lean-smt)
-- live in /srv/lab/lean/libraries/ with their own pinned lean-toolchain + caches.
EOF

  lake update
  lake exe cache get
  lake build repl
  lake build OffGridMathLab || true
  touch "$LEAN_ROOT/master-workspace/.lab_ready"
fi

# ==============================================================================
# STAGE 11: LEAN 4 DOMAIN VAULTS (SSD) + BARE LOCAL GIT MIRRORS (12 TB HDD)
# ==============================================================================
if [[ "$STAGE_LEAN_DOMAIN_VAULTS" -eq 1 ]]; then
  echo ">>> [Stage 11/20] Cloning & pre-building Lean 4 vaults (SSD) & bare git mirrors (HDD)..."
  cd "$LEAN_ROOT/libraries"

  # Tier 1: 21 Flagship Cross-Field Lean 4 Vaults (Cloned + Prebuilt on 2 TB SSD for instant lake/MCP import)
  # Note: HEPLean/PhysLean officially migrated to leanprover-community/physlib (now bundles Physlib + PhyslibAlpha + QuantumInfo)
  VAULT_REPOS=(
    # Core CS, Certified Numerics, ATP & SMT Tactics (isolated toolchains so they never conflict with master-workspace Mathlib)
    "https://github.com/leanprover/cslib.git"
    "https://github.com/alerad/leancert.git"
    "https://github.com/leanprover-community/duper.git"
    "https://github.com/ufmg-smite/lean-smt.git"
    # Physics, QFT, AQFT & Scientific Computing
    "https://github.com/lecopivo/SciLean.git"
    "https://github.com/leanprover-community/physlib.git"
    "https://github.com/hilbert6/hilbert6.git"
    # Broad Research-Level Math Hub (Lean FRO / Mathlib Initiative: Schemes, Optimal Transport W2/KL/Fokker-Planck, Analysis, etc.)
    "https://github.com/TauCetiProject/TauCeti.git"
    # Optimization, Statistical Learning Theory, Probability, Statistics & Stochastic Processes
    "https://github.com/optsuite/optlib.git"
    "https://github.com/StatLean/Stat-Lean.git"
    "https://github.com/YuanheZ/lean-stat-learning-theory.git"
    "https://github.com/RemyDegenne/brownian-motion.git"
    # Differential Geometry, Geometric Analysis, Harmonic Analysis & Measure Theory
    "https://github.com/qinz1yang/differential-geometry.git"
    "https://github.com/fpvandoorn/carleson.git"
    # Mathematical Logic & Model Theory Foundations
    "https://github.com/FormalizedFormalLogic/Foundation.git"
    # Lean 4 Automation, ATP Hammers, Benchmarks & Doc Generation
    "https://github.com/JOSHCLUNE/LeanHammer.git"
    "https://github.com/leanprover-community/lean-auto.git"
    "https://github.com/google-deepmind/formal-conjectures.git"
    "https://github.com/centaur-ai/Pantograph.git"
    "https://github.com/lean-dojo/LeanDojo-v2.git"
    "https://github.com/leanprover/doc-gen4.git"
  )

  for url in "${VAULT_REPOS[@]}"; do
    repo="$(basename "$url" .git)"
    if [[ "$repo" == "TauCeti" ]]; then
      echo "    [Tier 1 SSD] Setting up TauCeti (audited snapshot + trusted prebuilt olean cache)..."
      RESOLVED_TC_TAG="$TAUCETI_TAG"
      if [[ "$RESOLVED_TC_TAG" == "latest" ]]; then
        RESOLVED_TC_TAG="$(git ls-remote --tags --refs "$url" 'v*' 2>/dev/null | awk '{print $2}' | sed 's|refs/tags/||' | sort -V | tail -n 1 || true)"
        RESOLVED_TC_TAG="${RESOLVED_TC_TAG:-v4.38.0-rc2}"
      fi
      if [[ ! -d "$repo" ]]; then
        echo "      Cloning TauCeti at audited tag: $RESOLVED_TC_TAG"
        git clone --depth 1 --branch "$RESOLVED_TC_TAG" "$url" "$repo" || \
          git clone --depth 1 "$url" "$repo" || { echo "!!! Clone failed: $url"; continue; }
      elif [[ "$TAUCETI_KEEP_BRANCH" -ne 1 ]]; then
        echo "      Ensuring existing TauCeti clone is on audited tag: $RESOLVED_TC_TAG (set TAUCETI_KEEP_BRANCH=1 to keep current branch)"
        (
          cd "$repo"
          git fetch --depth 1 origin "refs/tags/${RESOLVED_TC_TAG}:refs/tags/${RESOLVED_TC_TAG}" 2>/dev/null || \
            git fetch --depth 1 origin tag "$RESOLVED_TC_TAG" 2>/dev/null || true
          git checkout "$RESOLVED_TC_TAG" 2>/dev/null || echo "      [WARN] Could not checkout tag $RESOLVED_TC_TAG; staying on current HEAD."
        )
      fi
      (
        cd "$repo"
        if [[ -f "lean-toolchain" ]]; then
          TC="$(cat lean-toolchain)"
          echo "      Installing pinned toolchain for TauCeti: $TC"
          elan toolchain install "$TC" || true
          # Fetch BOTH Mathlib's cache AND TauCeti's own trusted prebuilt olean cache (avoids compiling ~20M lines on CPU!)
          lake exe cache get || true
          lake cache get --package=TauCeti || \
            lake cache get --service tauceti --repo TauCetiProject/TauCeti --package TauCeti || \
            echo "      [WARN] TauCeti cache pull had warnings — check network/tag ($RESOLVED_TC_TAG)."
          if [[ "$TAUCETI_SOURCE_BUILD" -eq 1 ]]; then
            echo "      TAUCETI_SOURCE_BUILD=1 set; running full incremental lake build..."
            lake build || echo "      [WARN] Partial source build for TauCeti."
          else
            echo "      Verifying TauCeti prebuilt cache with a fast single-module smoke import..."
            SAMPLE_TC_FILE="$(find TauCeti -maxdepth 4 -name '*.lean' 2>/dev/null | head -n 1 || true)"
            if [[ -n "$SAMPLE_TC_FILE" ]]; then
              SAMPLE_MOD="${SAMPLE_TC_FILE%.lean}"
              SAMPLE_MOD="${SAMPLE_MOD//\//.}"
              printf 'import %s\n' "$SAMPLE_MOD" | lake env lean -c /dev/null --stdin >/dev/null 2>&1 && \
                echo "      [OK] Verified instant offline TauCeti import: $SAMPLE_MOD" || \
                echo "      [INFO] Sample module check ($SAMPLE_MOD) needs cache or on-demand build; source files ready."
            fi
          fi
        fi
      )
      continue
    fi

    echo "    [Tier 1 SSD] Setting up & pre-building Lean vault: $repo"
    if [[ ! -d "$repo" ]]; then
      git clone --depth 1 "$url" "$repo" || { echo "!!! Clone failed: $url"; continue; }
    fi
    (
      cd "$repo"
      if [[ -f "lean-toolchain" ]]; then
        TC="$(cat lean-toolchain)"
        echo "      Installing pinned toolchain for $repo: $TC"
        elan toolchain install "$TC" || true
        lake exe cache get || lake exe get_cache || true
        lake build || echo "      [WARN] Partial build for $repo — inspect manually if needed."
      fi
    )
  done

  # Tier 2: 37 Specialized Domain Lean 4 Vaults (Cloned onto 12 TB HDD -> $LEAN_DOMAIN_VAULTS_HDD;
  # symlinked at $LEAN_ROOT/domain-vaults; indexed into Qdrant; optionally prebuilt if LEAN_BUILD_TIER2=1)
  cd "$LEAN_DOMAIN_VAULTS_HDD"
  TIER2_LEAN_REPOS=(
    # Cross-Field Roadmaps, Adversarial Review Rubrics & Millennium Statements
    "https://github.com/TauCetiProject/TauCetiRoadmap.git"
    "https://github.com/TauCetiProject/TauCetiReview.git"
    "https://github.com/lean-dojo/LeanMillenniumPrizeProblems.git"
    # Quantum Computing, Quantum Info, Classical Mechanics, Lattice QCD & Materials Science
    "https://github.com/Timeroot/Lean-QuantumInfo.git"
    "https://github.com/google-deepmind/formal-quantum-computation.git"
    "https://github.com/richardsondx/lean-classical-mechanics.git"
    "https://github.com/lluiseriksson/qcd-su3-gap-and-3d-monopole-crystal-lean4.git"
    "https://github.com/richardsondx/lean-materials.git"
    # Optimization, ML Theory & Control Theory
    "https://github.com/verified-optimization/CvxLean.git"
    "https://github.com/GasStationManager/ArtificialTheorems.git"
    "https://github.com/forgi86/control-theory-in-lean.git"
    # Stochastic Calculus, Probability & Information Theory
    "https://github.com/formal-applied-math/mathfinlib.git"
    "https://github.com/abhmul/weak-simplex-conjecture-lean.git"
    "https://github.com/teorth/pfr.git"
    "https://github.com/jzuiddam/GroupTheoreticShannonCapacity.git"
    "https://github.com/spectra-research/shannon-capacity-lean.git"
    # Symplectic, Categorical Differential, Algebraic & Real Algebraic Geometry + Differential Topology
    "https://github.com/FormalCommons/symplectic-geometry.git"
    "https://github.com/peabrainiac/lean-catdg.git"
    "https://github.com/leanprover-community/sphere-eversion.git"
    "https://github.com/YaelDillies/Toric.git"
    "https://github.com/a-dangelo/Lean-AG.git"
    "https://github.com/matematiflo/RealAlgebraicGeometry.git"
    "https://github.com/FormalCommons/plane-curves.git"
    # Higher Categories, Homotopy Hypothesis, Lean 4 HoTT, Knot Theory & Category Tactics
    "https://github.com/higher-category-formalization/synthetic-and-analytic-higher-categories.git"
    "https://github.com/cadamcat/homotopy-hypothesis-lean4.git"
    "https://github.com/forked-from-1kasper/ground_zero.git"
    "https://github.com/shua/leanknot.git"
    "https://github.com/fraware/lean-yo.git"
    # Real/Complex/Harmonic/Spectral/Numerical Analysis & Signal Processing
    "https://github.com/teorth/analysis.git"
    "https://github.com/SmaniaD/UnbalancedHaarWavelet.git"
    "https://github.com/TVSuchty/nyquist-lean4.git"
    "https://github.com/MColbrook/lean-spectral-regularisation.git"
    # Number Theory (PNT, 8D Sphere Packing, Langlands, Elliptic Curves) & Operator Algebra Audits
    "https://github.com/AlexKontorovich/PrimeNumberTheoremAnd.git"
    "https://github.com/thefundamentaltheor3m/Sphere-Packing-Lean.git"
    "https://github.com/tamnd/langlands-lean.git"
    "https://github.com/daira/CompElliptic.git"
    "https://github.com/Quantyra/connes-rigidity-lean.git"
  )

  for url in "${TIER2_LEAN_REPOS[@]}"; do
    repo="$(basename "$url" .git)"
    echo "    [Tier 2 HDD] Cloning Lean domain vault: $repo"
    if [[ ! -d "$repo" ]]; then
      git clone --depth 1 "$url" "$repo" || { echo "    [WARN] Clone failed: $url"; continue; }
    fi
    if [[ "$LEAN_BUILD_TIER2" -eq 1 && -f "$repo/lean-toolchain" ]]; then
      (
        cd "$repo"
        TC="$(cat lean-toolchain)"
        elan toolchain install "$TC" || true
        lake exe cache get || lake exe get_cache || true
        lake build || echo "      [WARN] Partial build for Tier-2 $repo"
      )
    fi
  done

  # On-demand builder helper for any Tier-2 Lean vault (run while online before air-gap if you want .oleans cached)
  cat << EOF > "$SSD_ROOT/scripts/build-lean-vault.sh"
#!/usr/bin/env bash
set -euo pipefail
REPO_NAME="\${1:?Usage: \$0 <repo_name_under_domain-vaults> (e.g. CvxLean, symplectic-geometry, PrimeNumberTheoremAnd)}"
TARGET="$LEAN_DOMAIN_VAULTS_HDD/\$REPO_NAME"
if [[ ! -d "\$TARGET" ]]; then
  echo "!!! Vault not found at \$TARGET. Available Tier-2 vaults:"
  ls -1 "$LEAN_DOMAIN_VAULTS_HDD"
  exit 1
fi
cd "\$TARGET"
if [[ -f "lean-toolchain" ]]; then
  TC="\$(cat lean-toolchain)"
  echo ">>> Installing toolchain \$TC and fetching precompiled Mathlib cache for \$REPO_NAME..."
  elan toolchain install "\$TC"
fi
lake exe cache get || lake exe get_cache || true
lake build
echo ">>> Built \$REPO_NAME cleanly!"
EOF
  chmod +x "$SSD_ROOT/scripts/build-lean-vault.sh"

  # Bare git mirrors stored on the 12 TB HDD (symlinked at $LEAN_ROOT/git-mirrors)
  cd "$LEAN_GIT_MIRRORS"
  MIRRORS=(
    "https://github.com/leanprover-community/mathlib4.git"
    "https://github.com/leanprover-community/batteries.git"
    "https://github.com/leanprover-community/aesop.git"
    "https://github.com/leanprover-community/quote4.git"
    "https://github.com/leanprover-community/plausible.git"
    "https://github.com/leanprover-community/ProofWidgets4.git"
    "https://github.com/leanprover-community/repl.git"
    "https://github.com/leanprover-community/duper.git"
    "https://github.com/leanprover/cslib.git"
    "https://github.com/alerad/leancert.git"
    "https://github.com/ufmg-smite/lean-smt.git"
    "https://github.com/TauCetiProject/TauCeti.git"
    "https://github.com/TauCetiProject/TauCetiRoadmap.git"
    "https://github.com/TauCetiProject/TauCetiReview.git"
  )
  for url in "${MIRRORS[@]}"; do
    name="$(basename "$url")"
    [[ -d "$name" ]] || git clone --mirror "$url" || true
  done

  cat << EOF > "$SSD_ROOT/scripts/new-offline-lean-project.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_project}"
mkdir -p "\$PROJ_DIR/.kilo" "\$PROJ_DIR/.kilocode" "\$PROJ_DIR/.vscode"
cp "$LEAN_ROOT/master-workspace/lean-toolchain" "\$PROJ_DIR/"
cp "$LEAN_ROOT/master-workspace/lakefile.toml" "\$PROJ_DIR/"
cp "$LEAN_ROOT/master-workspace/lake-manifest.json" "\$PROJ_DIR/"
cp -a --reflink=auto "$LEAN_ROOT/master-workspace/.lake" "\$PROJ_DIR/.lake"
[[ -f "$LEAN_ROOT/master-workspace/.kilocodemodes" ]] && cp "$LEAN_ROOT/master-workspace/.kilocodemodes" "\$PROJ_DIR/"
[[ -f "$LEAN_ROOT/master-workspace/AGENTS.md" ]] && cp "$LEAN_ROOT/master-workspace/AGENTS.md" "\$PROJ_DIR/"
if [[ -f "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$(readlink -f "\$PROJ_DIR")|g" "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" > "\$PROJ_DIR/.kilo/kilo.jsonc"
fi
if [[ -f "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$(readlink -f "\$PROJ_DIR")|g" "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" > "\$PROJ_DIR/.kilocode/mcp.json"
fi
if [[ -f "$LEAN_ROOT/master-workspace/.vscode/mcp.json" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$(readlink -f "\$PROJ_DIR")|g" "$LEAN_ROOT/master-workspace/.vscode/mcp.json" > "\$PROJ_DIR/.vscode/mcp.json"
fi
echo ">>> Created air-gapped Lean 4 project at \$PROJ_DIR with prebuilt Mathlib4 + Lean MCP configs!"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-lean-project.sh"

  # Dedicated offline Tau Ceti downstream project scaffolder:
  # Pins TauCeti's exact lean-toolchain + local path dependency (WITHOUT a conflicting `require mathlib`),
  # links/copies prebuilt .lake/packages + wires lean-lsp-mcp & lean-explore-local for air-gapped proofs!
  cat << EOF > "$SSD_ROOT/scripts/new-offline-tauceti-project.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_tauceti_project}"
TC_DIR="$LEAN_ROOT/libraries/TauCeti"

if [[ ! -d "\$TC_DIR" || ! -f "\$TC_DIR/lean-toolchain" ]]; then
  echo "!!! TauCeti vault not found at \$TC_DIR. Run Stage 11 (STAGE_LEAN_DOMAIN_VAULTS=1) first."
  exit 1
fi

mkdir -p "\$PROJ_DIR/OffGridTauCetiLab" "\$PROJ_DIR/.kilo" "\$PROJ_DIR/.kilocode" "\$PROJ_DIR/.vscode" "\$PROJ_DIR/.lake"
ABS_PROJ="\$(readlink -f "\$PROJ_DIR")"

cp "\$TC_DIR/lean-toolchain" "\$PROJ_DIR/"
[[ -f "\$TC_DIR/lake-manifest.json" ]] && cp "\$TC_DIR/lake-manifest.json" "\$PROJ_DIR/"
if [[ -d "\$TC_DIR/.lake/packages" ]]; then
  cp -a --reflink=auto "\$TC_DIR/.lake/packages" "\$PROJ_DIR/.lake/packages"
fi

# Note: Require TauCeti via local path ONLY -- do NOT add a separate 'require mathlib' (TauCeti pins its own Mathlib).
cat << 'LAKEEOF' > "\$PROJ_DIR/lakefile.toml"
name = "OffGridTauCetiLab"
version = "0.1.0"
defaultTargets = ["OffGridTauCetiLab"]

[[lean_lib]]
name = "OffGridTauCetiLab"

[[require]]
name = "TauCeti"
path = "$LEAN_ROOT/libraries/TauCeti"
LAKEEOF

cat << 'LEANEOF' > "\$PROJ_DIR/OffGridTauCetiLab.lean"
-- Import specific Tau Ceti modules on demand (do NOT import root TauCeti.lean):
-- Example:
-- import TauCeti.Analysis.Complex.Conformal.RiemannMapping.Existence
import Mathlib.Data.Nat.Basic

theorem tauceti_project_ready (a b : Nat) : a + b = b + a := Nat.add_comm a b
LEANEOF

[[ -f "$LEAN_ROOT/master-workspace/.kilocodemodes" ]] && cp "$LEAN_ROOT/master-workspace/.kilocodemodes" "\$PROJ_DIR/"
[[ -f "$LEAN_ROOT/master-workspace/AGENTS.md" ]] && cp "$LEAN_ROOT/master-workspace/AGENTS.md" "\$PROJ_DIR/"
if [[ -f "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$ABS_PROJ|g" "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" > "\$PROJ_DIR/.kilo/kilo.jsonc"
fi
if [[ -f "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$ABS_PROJ|g" "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" > "\$PROJ_DIR/.kilocode/mcp.json"
fi
if [[ -f "$LEAN_ROOT/master-workspace/.vscode/mcp.json" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$ABS_PROJ|g" "$LEAN_ROOT/master-workspace/.vscode/mcp.json" > "\$PROJ_DIR/.vscode/mcp.json"
fi

echo ">>> Created air-gapped Tau Ceti Lean 4 project at \$ABS_PROJ"
echo ">>> Toolchain: \$(cat "\$PROJ_DIR/lean-toolchain")"
echo ">>> Open in VS Code / Kilo Code (lean-prover mode) and import specific TauCeti.<Area>.<Module> files directly."
echo ">>> Reference specs & adversarial review rubrics:"
echo "    Roadmap: $LEAN_DOMAIN_VAULTS_HDD/TauCetiRoadmap"
echo "    Review : $LEAN_DOMAIN_VAULTS_HDD/TauCetiReview"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-tauceti-project.sh"
fi

# ==============================================================================
# STAGE 12: LEAN-LSP-MCP, LOCAL LOOGLE INDEX & LEANEXPLORE LOCAL DB (SSD)
# ==============================================================================
if [[ "$STAGE_LEAN_MCP_AND_SEARCH" -eq 1 ]]; then
  echo ">>> [Stage 12/20] Installing lean-lsp-mcp, LeanExplore local DB, & local Loogle index (SSD)..."

  [[ -d "$SSD_ROOT/envs/lean-mcp" ]] || uv venv "$SSD_ROOT/envs/lean-mcp" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/lean-mcp/bin/python" \
    lean-lsp-mcp lean-explore

  cd "$SSD_ROOT/agents/repos"
  [[ -d lean-lsp-mcp ]] || git clone https://github.com/oOo0oOo/lean-lsp-mcp.git

  "$SSD_ROOT/envs/lean-mcp/bin/lean-explore" data fetch || \
    echo "!!! Run '$SSD_ROOT/envs/lean-mcp/bin/lean-explore data fetch' interactively to cache semantic DB."

  echo "    Warming up local Loogle index for $LEAN_ROOT/master-workspace..."
  LEAN_PROJECT_PATH="$LEAN_ROOT/master-workspace" \
  LEAN_LOOGLE_LOCAL=true \
  LEAN_LOOGLE_LOCAL_ONLY=true \
  LEAN_LOOGLE_CACHE_DIR="$LEAN_ROOT/loogle-cache" \
  timeout 900 "$SSD_ROOT/envs/lean-mcp/bin/lean-lsp-mcp" --loogle-local --help >/dev/null 2>&1 || true
fi

# ==============================================================================
# STAGE 13: 5-YEAR LANDMARK LLM/LRM LIBRARY (PDF/TEX ON HDD, QDRANT ON SSD)
# ==============================================================================
if [[ "$STAGE_RESEARCH_LIBRARY" -eq 1 ]]; then
  echo ">>> [Stage 13/20] Downloading 5-year landmark LLM/LRM papers (HDD), repro repos & Qdrant (SSD)..."
  load_conda

  cat << 'PYEOF' > "$LIB_ROOT/fetch_papers.py"
import json
import os
import tarfile
import time
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

LIB_ROOT = Path(os.environ.get("LIB_ROOT", "/srv/lab/library"))
PDF_DIR = Path(os.environ.get("LIB_PDF_DIR", str(LIB_ROOT / "pdfs")))
SRC_DIR = Path(os.environ.get("LIB_LATEX_DIR", str(LIB_ROOT / "latex_src")))

PAPERS = [
    # Foundations & Efficiency
    ("2106.09685", "lora"),
    ("2201.11903", "chain_of_thought"),
    ("2203.02155", "instructgpt"),
    ("2203.15556", "chinchilla_scaling_laws"),
    ("2205.14135", "flashattention_1"),
    ("2302.13971", "llama_1"),
    ("2305.10601", "tree_of_thoughts"),
    ("2305.14314", "qlora"),
    ("2305.18290", "dpo"),
    ("2305.20050", "lets_verify_step_by_step"),
    ("2307.08691", "flashattention_2"),
    ("2401.04088", "mixtral_of_experts"),
    ("2407.08608", "flashattention_3"),
    # Scale, MoE & Sparse Attention
    ("2405.04434", "deepseek_v2_mla"),
    ("2412.19437", "deepseek_v3"),
    ("2502.11089", "deepseek_native_sparse_attention"),
    ("2505.09388", "qwen3_technical_report"),
    ("2609.38832", "namoh_mixture_of_head_sparse_attention"),
    # Large Reasoning Models (LRMs), Test-Time Compute & RLVR
    ("2402.03300", "deepseekmath_grpo"),
    ("2403.09629", "quiet_star"),
    ("2408.03314", "scaling_test_time_compute_optimally"),
    ("2501.12599", "kimi_k1_5"),
    ("2501.12948", "deepseek_r1"),
    ("2501.17161", "sft_memorizes_rl_generalizes"),
    ("2501.19393", "s1_simple_test_time_scaling"),
    ("2502.03387", "limo_less_is_more_for_reasoning"),
    ("2502.14768", "logic_rl_rule_based_reasoning"),
    ("2503.14476", "dapo_open_source_rl"),
    ("2504.13837", "does_rl_incentivize_reasoning_beyond_base"),
    # Post-LLM, SSM, Latent Reasoning, Memory & Diffusion LMs
    ("2301.08243", "i_jepa"),
    ("2312.00752", "mamba_1"),
    ("2405.21060", "mamba_2_ssd"),
    ("2412.06769", "coconut_continuous_latent_thought"),
    ("2412.09871", "byte_latent_transformer"),
    ("2501.00663", "titans_test_time_memory"),
    ("2502.09992", "llada_diffusion_llm"),
    ("2504.12216", "d1_diffusion_llm_rl_reasoning"),
    ("2505.23648", "cot2_continuous_parallel_thought"),
    ("2511.15927", "diffumamba_diffusion_mamba"),
]

HEADERS = {"User-Agent": "OffGridResearchLab/1.0 (local-academic-archive)"}


def download_file(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 1024:
        return
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=60) as r, open(dest, "wb") as f:
        f.write(r.read())
    time.sleep(3.1)


catalog = []
bib_entries = []

for arxiv_id, slug in PAPERS:
    print(f"==> Fetching {arxiv_id} ({slug})...")
    pdf_path = PDF_DIR / f"{arxiv_id}_{slug}.pdf"
    src_tar = SRC_DIR / f"{arxiv_id}_{slug}.tar.gz"
    src_extract = SRC_DIR / f"{arxiv_id}_{slug}"

    try:
        api_url = f"http://export.arxiv.org/api/query?id_list={arxiv_id}"
        req = urllib.request.Request(api_url, headers=HEADERS)
        xml_data = urllib.request.urlopen(req, timeout=30).read()
        root = ET.fromstring(xml_data)
        ns = {"a": "http://www.w3.org/2005/Atom"}
        entry = root.find("a:entry", ns)
        title = " ".join(entry.find("a:title", ns).text.split())
        summary = " ".join(entry.find("a:summary", ns).text.split())
        published = entry.find("a:published", ns).text[:10]
        authors = [a.find("a:name", ns).text for a in entry.findall("a:author", ns)]

        download_file(f"https://export.arxiv.org/pdf/{arxiv_id}.pdf", pdf_path)
        download_file(f"https://export.arxiv.org/e-print/{arxiv_id}", src_tar)

        if not src_extract.exists():
            src_extract.mkdir(parents=True, exist_ok=True)
            try:
                with tarfile.open(src_tar, "r:*") as tf:
                    tf.extractall(src_extract, filter="data")
            except Exception:
                pass

        catalog.append(
            {
                "arxiv_id": arxiv_id,
                "slug": slug,
                "title": title,
                "published": published,
                "authors": authors,
                "abstract": summary,
                "pdf_path": str(pdf_path),
                "latex_dir": str(src_extract),
            }
        )

        author_str = " and ".join(authors[:6]) + (" and others" if len(authors) > 6 else "")
        bib_entries.append(
            f"@article{{{slug}_{published[:4]},\n"
            f"  title={{{title}}},\n"
            f"  author={{{author_str}}},\n"
            f"  year={{{published[:4]}}},\n"
            f"  eprint={{{arxiv_id}}},\n"
            f"  archivePrefix={{arXiv}},\n"
            f"  file={{:{pdf_path}:PDF}}\n}}\n"
        )
    except Exception as e:
        print(f"    [WARN] Failed {arxiv_id}: {e}")

(LIB_ROOT / "catalog.json").write_text(json.dumps(catalog, indent=2))
(LIB_ROOT / "library.bib").write_text("\n".join(bib_entries))
print(f">>> Saved {len(catalog)} papers to {LIB_ROOT}/catalog.json and library.bib")
PYEOF

  if [[ "$STAGE_13A_FETCH_PAPERS" -eq 1 ]]; then
    echo "    [Stage 13A] Fetching 39 curated LLM/LRM papers (resumable; skips existing files)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/fetch_papers.py"
  else
    echo "    [Stage 13A] Skipped (STAGE_13A_FETCH_PAPERS=0)"
  fi

  if [[ "$STAGE_13B_CLONE_REPROS" -eq 1 ]]; then
    echo "    [Stage 13B] Cloning 13 landmark LLM/LRM reproduction repos (skips existing)..."
    cd "$LIB_ROOT/repos"
    REPRO_REPOS=(
      "https://github.com/volcengine/verl.git"
      "https://github.com/huggingface/open-r1.git"
      "https://github.com/simplescaling/s1.git"
      "https://github.com/GAIR-NLP/LIMO.git"
      "https://github.com/Unakar/Logic-RL.git"
      "https://github.com/facebookresearch/coconut.git"
      "https://github.com/ML-GSAI/LLaDA.git"
      "https://github.com/dllm-reasoning/d1.git"
      "https://github.com/deepseek-ai/DeepSeek-V3.git"
      "https://github.com/facebookresearch/blt.git"
      "https://github.com/state-spaces/mamba.git"
      "https://github.com/EleutherAI/lm-evaluation-harness.git"
      "https://github.com/Dao-AILab/flash-attention.git"
    )
    for url in "${REPRO_REPOS[@]}"; do
      name="$(basename "$url" .git)"
      [[ -d "$name" ]] || git clone --depth 1 "$url" || echo "!!! Failed to clone $url"
    done
  else
    echo "    [Stage 13B] Skipped (STAGE_13B_CLONE_REPROS=0)"
  fi

  cat << 'PYEOF' > "$LIB_ROOT/index_library.py"
#!/usr/bin/env python3
"""
Resumable, checkpointed, verbose Qdrant indexer for the 39 curated LLM/LRM papers.
- Never deletes an existing collection unless `--reset` is passed.
- Tracks completed papers in SQLite WAL state DB ($LIB_ROOT/index_state.sqlite).
- Uses deterministic UUIDv5 IDs and BF16 on ROCm GPU for fast, idempotent upserts.
"""
import argparse
import json
import os
import sqlite3
import time
import uuid
from pathlib import Path

import fitz  # PyMuPDF
import torch
from qdrant_client import QdrantClient
from qdrant_client.models import Distance, PointStruct, VectorParams
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
MODEL_DIR = MODELS_DIR / "embeddings/bge-m3"
STATE_DB = LIB_ROOT / "index_state.sqlite"
COLLECTION = "llm_lrm_research_library"


def ts() -> str:
    return time.strftime("%H:%M:%S")


def init_state_db() -> sqlite3.Connection:
    conn = sqlite3.connect(str(STATE_DB), timeout=60)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS curated_papers_done (
            arxiv_id TEXT PRIMARY KEY,
            chunk_count INTEGER NOT NULL,
            source_fmt TEXT NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.commit()
    return conn


def chunk_text(text: str, size: int = 1800, overlap: int = 250) -> list[str]:
    chunks, i = [], 0
    while i < len(text):
        chunks.append(text[i : i + size])
        i += size - overlap
    return chunks


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--reset", action="store_true", help="Wipe collection and SQLite checkpoint before indexing")
    ap.add_argument("--batch-size", type=int, default=32)
    args = ap.parse_args()

    conn = init_state_db()
    client = QdrantClient(url=os.environ.get("QDRANT_URL", "http://127.0.0.1:6333"), timeout=120)

    if args.reset:
        print(f"[{ts()}] --reset requested: clearing '{COLLECTION}' and paper checkpoints...", flush=True)
        if client.collection_exists(COLLECTION):
            client.delete_collection(COLLECTION)
        conn.execute("DELETE FROM curated_papers_done")
        conn.commit()

    if not client.collection_exists(COLLECTION):
        client.create_collection(
            collection_name=COLLECTION,
            vectors_config=VectorParams(size=1024, distance=Distance.COSINE),
        )

    done_ids = {r[0] for r in conn.execute("SELECT arxiv_id FROM curated_papers_done")}
    catalog = json.loads((LIB_ROOT / "catalog.json").read_text())
    pending = [p for p in catalog if p["arxiv_id"] not in done_ids]

    print(
        f"[{ts()}] Curated papers: {len(catalog)} total | {len(done_ids)} already checkpointed | {len(pending)} remaining",
        flush=True,
    )
    if not pending:
        print(f"[{ts()}] All curated papers already indexed in '{COLLECTION}'. Nothing to redo.", flush=True)
        conn.close()
        return

    model_kwargs = {"torch_dtype": torch.bfloat16} if torch.cuda.is_available() else {}
    embedder = SentenceTransformer(
        str(MODEL_DIR) if MODEL_DIR.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
    )
    embedder.max_seq_length = 2048
    print(f"[{ts()}] Loaded bge-m3 on device={embedder.device} (bf16={torch.cuda.is_available()})", flush=True)

    for idx_p, paper in enumerate(pending, 1):
        t0 = time.time()
        aid = paper["arxiv_id"]
        latex_dir = Path(paper["latex_dir"])
        tex_files = list(latex_dir.rglob("*.tex"))
        if tex_files:
            full_text = "\n\n".join(f.read_text(errors="ignore") for f in tex_files)
            source_fmt = "latex"
        else:
            doc = fitz.open(paper["pdf_path"])
            full_text = "\n".join(page.get_text() for page in doc)
            doc.close()
            source_fmt = "pdf"

        chunks = chunk_text(full_text)
        if not chunks:
            conn.execute(
                "INSERT OR REPLACE INTO curated_papers_done VALUES (?, 0, ?, ?)",
                (aid, source_fmt, time.time()),
            )
            conn.commit()
            continue

        vectors = embedder.encode(
            chunks,
            batch_size=args.batch_size,
            normalize_embeddings=True,
            show_progress_bar=False,
        )
        pts = [
            PointStruct(
                id=str(uuid.uuid5(uuid.NAMESPACE_URL, f"paper:{aid}:{i}")),
                vector=vec.tolist(),
                payload={
                    "arxiv_id": aid,
                    "slug": paper["slug"],
                    "title": paper["title"],
                    "published": paper["published"],
                    "source_fmt": source_fmt,
                    "chunk_idx": i,
                    "text": chunk,
                },
            )
            for i, (chunk, vec) in enumerate(zip(chunks, vectors))
        ]
        for s in range(0, len(pts), 256):
            client.upsert(collection_name=COLLECTION, points=pts[s : s + 256])

        conn.execute(
            "INSERT OR REPLACE INTO curated_papers_done VALUES (?, ?, ?, ?)",
            (aid, len(pts), source_fmt, time.time()),
        )
        conn.commit()
        dt = time.time() - t0
        print(
            f"[{ts()}] [{idx_p:2d}/{len(pending):2d}] Indexed arXiv:{aid} ({paper['slug']}) | "
            f"{len(pts):4d} chunks ({source_fmt}) in {dt:.1f}s",
            flush=True,
        )

    conn.close()
    print(f"[{ts()}] >>> Finished indexing curated papers into '{COLLECTION}'.", flush=True)


if __name__ == "__main__":
    main()
PYEOF

  cat << 'PYEOF' > "$LIB_ROOT/index_lean_vault.py"
#!/usr/bin/env python3
"""
Compartmentalized, Checkpointed, Low-RAM, Multi-GPU-Capable Lean 4 Vault Indexer.
- NEVER deletes an existing 'lean4_formal_vault' collection unless `--reset` is passed.
- Checkpoints every completed `.lean` file in SQLite WAL ($LIB_ROOT/index_state.sqlite)
  by (file_path, mtime_ns, size_bytes) AFTER Qdrant upsert succeeds -> safe to Ctrl+C
  or recover from OOM/crash with ZERO repeated work!
- Uses BF16 on ROCm GPU + max_seq_length=1024 + per-file streaming + periodic gc.collect()
  so memory stays flat (~4-8 GB instead of 68 GB) and speed is ~3-4x faster.
- Supports `--scope non-tauceti|tauceti|all`, `--repo <name>`, and `--shard <i/N>`
  so both AMD R9700 GPUs can index in parallel via ROCR_VISIBLE_DEVICES=0 / 1.
"""
import argparse
import gc
import os
import re
import resource
import signal
import sqlite3
import sys
import time
import uuid
from pathlib import Path

import torch
from qdrant_client import QdrantClient, models
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
LEAN_ROOT = Path(os.environ.get("LEAN_ROOT", str(SSD_ROOT / "lean")))
LEAN_DOMAIN_VAULTS = Path(os.environ.get("LEAN_DOMAIN_VAULTS_HDD", "/mnt/lab-hdd/lab-data/lean/domain-vaults"))
ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains"))
QDRANT_URL = os.environ.get("QDRANT_URL", "http://127.0.0.1:6333")
STATE_DB = LIB_ROOT / "index_state.sqlite"
COLLECTION = "lean4_formal_vault"

DECL_RE = re.compile(
    r"(?:^|\n)(?:/--[\s\S]*?-/\s*)?(?:@\[[^\]]+\]\s*)*(?:noncomputable\s+|private\s+|protected\s+)*"
    r"(theorem|lemma|def|structure|class|abbrev|inductive)\s+([A-Za-z0-9_'.]+)",
    re.MULTILINE,
)

SCAN_ROOTS = [
    ("tier1_ssd", LEAN_ROOT / "libraries"),
    ("tier2_hdd", LEAN_DOMAIN_VAULTS),
    ("stage20_lean", ARXIV_DOMAINS_DIR / "living_libraries/topo_nt_sp_prob_repos"),
    ("stage20_lean", ARXIV_DOMAINS_DIR / "living_libraries/oa_operads_tqft_topos_repos"),
]

SKIP_PARTS = {".lake", ".git", "build", "node_modules", "docbuild", "html"}

_STOP_REQUESTED = False


def _handle_signal(signum, _frame):
    global _STOP_REQUESTED
    _STOP_REQUESTED = True
    print(f"\n[{ts()}] [SIGNAL {signum}] Graceful stop requested — finishing current file & saving checkpoint...", flush=True)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def rss_gb() -> float:
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024.0 * 1024.0)


def fmt_eta(seconds: float) -> str:
    if seconds <= 0 or seconds > 86400 * 7:
        return "--"
    m, s = divmod(int(seconds), 60)
    h, m = divmod(m, 60)
    return f"{h}h{m:02d}m" if h else f"{m}m{s:02d}s"


def init_state_db() -> sqlite3.Connection:
    STATE_DB.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(STATE_DB), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA busy_timeout=60000;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS lean_files_done (
            file_path TEXT PRIMARY KEY,
            repo TEXT NOT NULL,
            tier TEXT NOT NULL,
            mtime_ns INTEGER NOT NULL,
            size_bytes INTEGER NOT NULL,
            decl_count INTEGER NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_lean_done_repo ON lean_files_done(repo);")
    conn.commit()
    return conn


def ensure_collection(client: QdrantClient, reset: bool) -> None:
    if reset and client.collection_exists(COLLECTION):
        print(f"[{ts()}] --reset requested: deleting existing '{COLLECTION}' collection...", flush=True)
        client.delete_collection(COLLECTION)
    if not client.collection_exists(COLLECTION):
        try:
            client.create_collection(
                collection_name=COLLECTION,
                vectors_config=models.VectorParams(size=1024, distance=models.Distance.COSINE, on_disk=True),
                quantization_config=models.ScalarQuantization(
                    scalar=models.ScalarQuantizationConfig(type=models.ScalarType.INT8, quantile=0.99, always_ram=True)
                ),
            )
            client.create_payload_index(COLLECTION, "repo", models.PayloadSchemaType.KEYWORD)
            client.create_payload_index(COLLECTION, "kind", models.PayloadSchemaType.KEYWORD)
        except Exception as exc:
            # Safe if a sibling GPU shard created the collection concurrently
            if not client.collection_exists(COLLECTION):
                raise exc


def extract_lean_chunks(lean_file: Path, repo_name: str, tier: str) -> list[dict]:
    try:
        text = lean_file.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return []
    matches = list(DECL_RE.finditer(text))
    if not matches:
        return []
    chunks = []
    rel_key = str(lean_file)
    for idx, m in enumerate(matches):
        start = m.start()
        end = matches[idx + 1].start() if idx + 1 < len(matches) else len(text)
        snippet = text[start:end].strip()[:1400]
        if len(snippet) < 30:
            continue
        line_no = text.count("\n", 0, m.start()) + 1
        chunks.append(
            {
                "id_key": f"{tier}:{repo_name}:{rel_key}:{line_no}:{m.group(2)}",
                "tier": tier,
                "repo": repo_name,
                "kind": m.group(1),
                "name": m.group(2),
                "file_path": rel_key,
                "line": line_no,
                "text": f"[{repo_name}] {m.group(1)} {m.group(2)} ({lean_file.name}:{line_no})\n{snippet}",
            }
        )
    return chunks


def upsert_with_retry(client: QdrantClient, pts: list[models.PointStruct], retries: int = 4) -> None:
    for attempt in range(retries):
        try:
            client.upsert(collection_name=COLLECTION, points=pts, wait=False)
            return
        except Exception as exc:
            if attempt + 1 == retries:
                raise
            wait_s = 2.0 * (attempt + 1)
            print(f"[{ts()}] [WARN] Qdrant upsert retry {attempt+1}/{retries} after {wait_s:.0f}s ({exc})", flush=True)
            time.sleep(wait_s)


def discover_repos(scope: str, repo_filter: str) -> list[tuple[str, Path]]:
    repos: list[tuple[str, Path]] = []
    seen = set()
    for tier, root in SCAN_ROOTS:
        if not root.exists():
            continue
        for repo_dir in sorted(p for p in root.iterdir() if p.is_dir()):
            name = repo_dir.name
            if name in seen:
                continue
            if repo_filter and name != repo_filter:
                continue
            if scope == "non-tauceti" and name == "TauCeti":
                continue
            if scope == "tauceti" and name != "TauCeti":
                continue
            seen.add(name)
            repos.append((tier, repo_dir))
    # Always process normal repos before TauCeti if scope == "all"
    repos.sort(key=lambda item: (1 if item[1].name == "TauCeti" else 0, item[0], item[1].name.lower()))
    return repos


def main() -> None:
    signal.signal(signal.SIGINT, _handle_signal)
    signal.signal(signal.SIGTERM, _handle_signal)

    ap = argparse.ArgumentParser(description="Resumable, compartmentalized Lean 4 Qdrant indexer")
    ap.add_argument("--scope", choices=["non-tauceti", "tauceti", "all"], default=None)
    ap.add_argument("--repo", default="", help="Index only a single repository name (e.g. TauCeti, physlib)")
    ap.add_argument("--shard", default="0/1", help="Deterministic file shard i/N for multi-GPU workers (e.g. 0/2, 1/2)")
    ap.add_argument("--batch-size", type=int, default=int(os.environ.get("LEAN_EMBED_BATCH", "128")))
    ap.add_argument("--max-seq-len", type=int, default=int(os.environ.get("LEAN_MAX_SEQ_LEN", "1024")))
    ap.add_argument("--reset", action="store_true", help="Wipe collection + checkpoint DB before indexing")
    args = ap.parse_args()

    shard_idx, shard_total = (int(x) for x in args.shard.split("/"))
    assert 0 <= shard_idx < shard_total

    if args.scope is None:
        args.scope = "all" if os.environ.get("INDEX_TAUCETI", "1") == "1" else "non-tauceti"

    tag = f"[Shard {shard_idx+1}/{shard_total} | {args.scope}]"
    conn = init_state_db()
    if args.reset and shard_idx == 0:
        conn.execute("DELETE FROM lean_files_done")
        conn.commit()

    client = QdrantClient(url=QDRANT_URL, timeout=120)
    ensure_collection(client, reset=(args.reset and shard_idx == 0))

    repos = discover_repos(args.scope, args.repo)
    print(f"[{ts()}] {tag} Discovered {len(repos)} target Lean 4 repo(s) to scan.", flush=True)

    # Load existing checkpoints into a lightweight dict: path -> (mtime_ns, size_bytes)
    done_map = {
        row[0]: (row[1], row[2])
        for row in conn.execute("SELECT file_path, mtime_ns, size_bytes FROM lean_files_done")
    }

    # Pre-scan pending files per repo (fast metadata walk, zero file content held in RAM)
    repo_work: list[tuple[str, str, list[Path]]] = []
    total_files_pending = 0
    total_files_skipped = 0
    for tier, repo_dir in repos:
        all_files = sorted(
            f for f in repo_dir.rglob("*.lean")
            if not any(part in SKIP_PARTS for part in f.parts)
        )
        if not all_files:
            continue
        pending_files = []
        for idx_f, lf in enumerate(all_files):
            if idx_f % shard_total != shard_idx:
                continue
            try:
                st = lf.stat()
            except OSError:
                continue
            prev = done_map.get(str(lf))
            if prev is not None and prev == (st.st_mtime_ns, st.st_size):
                total_files_skipped += 1
                continue
            pending_files.append(lf)
        if pending_files:
            repo_work.append((tier, repo_dir.name, pending_files))
            total_files_pending += len(pending_files)

    print(
        f"[{ts()}] {tag} Checkpoint summary: {total_files_skipped:,d} files ALREADY indexed (skipped) | "
        f"{total_files_pending:,d} files pending across {len(repo_work)} repo(s).",
        flush=True,
    )
    if total_files_pending == 0:
        print(f"[{ts()}] {tag} Nothing to do — all target Lean files are already checkpointed in Qdrant!", flush=True)
        conn.close()
        return

    model_dir = MODELS_DIR / "embeddings/bge-m3"
    use_bf16 = torch.cuda.is_available()
    model_kwargs = {"torch_dtype": torch.bfloat16} if use_bf16 else {}
    embedder = SentenceTransformer(
        str(model_dir) if model_dir.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
    )
    embedder.max_seq_length = args.max_seq_len
    print(
        f"[{ts()}] {tag} Loaded bge-m3 on device={embedder.device} (bf16={use_bf16}, "
        f"batch={args.batch_size}, max_seq={args.max_seq_len}, RAM={rss_gb():.1f} GB)",
        flush=True,
    )

    t_start = time.time()
    files_done_now = 0
    decls_done_now = 0
    last_log_t = t_start

    for r_idx, (tier, repo_name, pending_files) in enumerate(repo_work, 1):
        if _STOP_REQUESTED:
            break
        repo_t0 = time.time()
        repo_decls = 0
        print(
            f"[{ts()}] {tag} >>> Repo {r_idx}/{len(repo_work)}: {repo_name} ({tier}) — {len(pending_files):,d} pending .lean files",
            flush=True,
        )

        buf_chunks: list[dict] = []
        buf_file_meta: list[tuple[str, str, str, int, int, int, float]] = []

        def flush_window() -> None:
            nonlocal decls_done_now, repo_decls, files_done_now
            if buf_chunks:
                vecs = embedder.encode(
                    [c["text"] for c in buf_chunks],
                    batch_size=args.batch_size,
                    normalize_embeddings=True,
                    show_progress_bar=False,
                )
                pts = [
                    models.PointStruct(
                        id=str(uuid.uuid5(uuid.NAMESPACE_URL, c["id_key"])),
                        vector=v.tolist(),
                        payload=c,
                    )
                    for c, v in zip(buf_chunks, vecs)
                ]
                for s in range(0, len(pts), 256):
                    upsert_with_retry(client, pts[s : s + 256])
                decls_done_now += len(buf_chunks)
                repo_decls += len(buf_chunks)
                del vecs, pts
                buf_chunks.clear()
            if buf_file_meta:
                conn.executemany(
                    "INSERT OR REPLACE INTO lean_files_done VALUES (?, ?, ?, ?, ?, ?, ?)",
                    buf_file_meta,
                )
                conn.commit()
                files_done_now += len(buf_file_meta)
                buf_file_meta.clear()

        for f_i, lf in enumerate(pending_files, 1):
            if _STOP_REQUESTED:
                break
            try:
                st = lf.stat()
            except OSError:
                continue
            cs = extract_lean_chunks(lf, repo_name, tier)
            buf_chunks.extend(cs)
            buf_file_meta.append((str(lf), repo_name, tier, st.st_mtime_ns, st.st_size, len(cs), time.time()))

            if len(buf_chunks) >= 256 or len(buf_file_meta) >= 25:
                flush_window()

            now = time.time()
            if now - last_log_t >= 10.0 or f_i == len(pending_files):
                elapsed = max(0.1, now - t_start)
                f_rate = files_done_now / elapsed
                d_rate = decls_done_now / elapsed
                eta = (total_files_pending - files_done_now) / f_rate if f_rate > 0 else 0.0
                pct = 100.0 * files_done_now / max(1, total_files_pending)
                print(
                    f"[{ts()}] {tag} [{repo_name}] file {f_i:,d}/{len(pending_files):,d} | "
                    f"overall {files_done_now:,d}/{total_files_pending:,d} ({pct:5.1f}%) | "
                    f"{decls_done_now:,d} decls ({d_rate:5.0f}/s) | ETA {fmt_eta(eta)} | RAM {rss_gb():.1f} GB",
                    flush=True,
                )
                last_log_t = now
                if files_done_now % 500 == 0:
                    gc.collect()
                    if torch.cuda.is_available():
                        torch.cuda.empty_cache()

        flush_window()
        print(
            f"[{ts()}] {tag} [DONE] {repo_name}: +{repo_decls:,d} decls in {time.time() - repo_t0:.1f}s",
            flush=True,
        )

    conn.close()
    status = "PAUSED cleanly (resume anytime)" if _STOP_REQUESTED else "COMPLETE"
    print(
        f"[{ts()}] {tag} >>> {status}: +{decls_done_now:,d} declarations across {files_done_now:,d} files "
        f"in {fmt_eta(time.time() - t_start)}.",
        flush=True,
    )


if __name__ == "__main__":
    main()
PYEOF

  ensure_qdrant_running

  if [[ "$STAGE_13C_INDEX_PAPERS" -eq 1 ]]; then
    echo "    [Stage 13C] Indexing 39 curated papers into Qdrant (resumable, live output)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_library.py" \
      | tee -a "$LIB_ROOT/logs/index_library.log"
  else
    echo "    [Stage 13C] Skipped (STAGE_13C_INDEX_PAPERS=0)"
  fi

  if [[ "$STAGE_13D_INDEX_LEAN" -eq 1 ]]; then
    echo "    [Stage 13D-1] Indexing all 57 standard Tier-1/Tier-2/Stage-20 Lean vaults (fast, ~2-5 min, resumable)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_lean_vault.py" \
      --scope non-tauceti | tee -a "$LIB_ROOT/logs/index_lean_vault.log" || true

    if [[ "$STAGE_13D_INDEX_TAUCETI" -eq 1 && "$INDEX_TAUCETI" -eq 1 && -d "$LEAN_ROOT/libraries/TauCeti" ]]; then
      GPU_CNT="$(conda run -n lab-library-mcp python -c 'import torch; print(torch.cuda.device_count())' 2>/dev/null || echo 1)"
      if [[ "$GPU_CNT" -ge 2 ]]; then
        echo "    [Stage 13D-2] Indexing TauCeti (~1.12M decls) across BOTH R9700 GPUs in parallel (BF16, checkpointed per file)..."
        PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=0" conda run --no-capture-output -n lab-library-mcp \
          python -u "$LIB_ROOT/index_lean_vault.py" --scope tauceti --shard 0/2 \
          2>&1 | tee -a "$LIB_ROOT/logs/index_tauceti_gpu0.log" &
        PID0=$!
        PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=1" conda run --no-capture-output -n lab-library-mcp \
          python -u "$LIB_ROOT/index_lean_vault.py" --scope tauceti --shard 1/2 \
          2>&1 | tee -a "$LIB_ROOT/logs/index_tauceti_gpu1.log" &
        PID1=$!
        wait "$PID0" || true
        wait "$PID1" || true
      else
        echo "    [Stage 13D-2] Indexing TauCeti (~1.12M decls) on single GPU (BF16, checkpointed per file)..."
        PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_lean_vault.py" \
          --scope tauceti | tee -a "$LIB_ROOT/logs/index_tauceti_gpu0.log" || true
      fi
    else
      echo "    [Stage 13D-2] TauCeti indexing deferred (STAGE_13D_INDEX_TAUCETI=$STAGE_13D_INDEX_TAUCETI, INDEX_TAUCETI=$INDEX_TAUCETI)."
    fi
  else
    echo "    [Stage 13D] Skipped (STAGE_13D_INDEX_LEAN=0)"
  fi

  cat << 'PYEOF' > "$SSD_ROOT/agents/mcp_servers/research_library_mcp.py"
"""
Offline Local Research Library MCP Server (0 GB VRAM — strictly CPU + System RAM).
Provides semantic search AND direct full-text reading across:
  1. Curated 5-year LLM/LRM landmark library (raw LaTeX + PDFs)
  2. 5-year ICLR & NeurIPS (2022-2026) conference archive (~40K papers + local GitHub repos)
  3. 15-year 19-category arXiv math/physics/opt/logic vault (~500K-600K papers)
"""
import json
import os
import re
import sqlite3
import threading
from pathlib import Path

from mcp.server.fastmcp import FastMCP
from qdrant_client import QdrantClient

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
DATA_ROOT = Path(os.environ.get("DATA_ROOT", "/mnt/lab-hdd/lab-data"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
CONFERENCES_DIR = Path(os.environ.get("CONFERENCES_DIR", str(SSD_ROOT / "conferences")))
ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", str(SSD_ROOT / "arxiv-domains")))
BOOKS_DIR = Path(os.environ.get("BOOKS_DIR", str(SSD_ROOT / "books")))
QDRANT_URL = os.environ.get("QDRANT_URL", "http://127.0.0.1:6333")
EMBED_DEVICE = os.environ.get("RESEARCH_MCP_DEVICE", "cpu")  # Pinned to CPU so 64 GB VRAM stays 100% free for NemoChonk

MCP_LOG_FILE = Path(os.environ.get("MCP_ACTIVITY_LOG", str(SSD_ROOT / "workspace/logs/mcp_activity.log")))
MCP_VERBOSE = os.environ.get("MCP_VERBOSE", "1") == "1"


def _log_mcp(tool_name: str, detail: str, elapsed_ms: float | None = None) -> None:
    try:
        MCP_LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
        stamp = __import__("time").strftime("%Y-%m-%d %H:%M:%S")
        dur = f" ({elapsed_ms:.0f} ms)" if elapsed_ms is not None else ""
        line = f"[{stamp}] [MCP:local-research-library] {tool_name}{dur} | {detail}\n"
        with open(MCP_LOG_FILE, "a", encoding="utf-8") as f:
            f.write(line)
        if MCP_VERBOSE:
            __import__("sys").stderr.write(line)
            __import__("sys").stderr.flush()
    except Exception:
        pass


mcp = FastMCP("local-research-library")

_embedder = None
_embedder_lock = threading.Lock()
_client = None


def _get_client() -> QdrantClient:
    global _client
    if _client is None:
        _client = QdrantClient(url=QDRANT_URL, timeout=60)
    return _client


def _get_embedder():
    """Lazy-load BAAI/bge-m3 strictly on CPU so MCP startup is instant and uses 0 GB VRAM."""
    global _embedder
    if _embedder is None:
        with _embedder_lock:
            if _embedder is None:
                from sentence_transformers import SentenceTransformer

                model_dir = MODELS_DIR / "embeddings/bge-m3"
                _embedder = SentenceTransformer(
                    str(model_dir),
                    device=EMBED_DEVICE,
                    local_files_only=True,
                )
    return _embedder


def _is_allowed_local_path(p: Path) -> bool:
    try:
        resolved = p.resolve()
    except Exception:
        return False
    allowed_roots = [SSD_ROOT.resolve(), DATA_ROOT.resolve()]
    return any(resolved == r or r in resolved.parents for r in allowed_roots)


@mcp.tool()
def search_papers(query: str, top_k: int = 6) -> str:
    """Semantic search over the curated 39-paper LLM/LRM library (raw LaTeX equations & PDFs)."""
    _log_mcp("search_papers", f"query={query!r} top_k={top_k}")
    client = _get_client()
    col = "llm_lrm_research_library"
    if not client.collection_exists(col):
        return f"Collection '{col}' not found at {QDRANT_URL}. Ensure lab-qdrant is running and Stage 13 completed."
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    hits = client.query_points(collection_name=col, query=vec, limit=top_k).points
    out = []
    for h in hits:
        p = h.payload
        out.append(
            f"[{p['arxiv_id']} | {p['title']} ({p['published']}) | fmt={p['source_fmt']} | score={h.score:.3f}]\n"
            f"{p['text']}\n---"
        )
    return "\n".join(out) if out else f"No matches for '{query}'."


@mcp.tool()
def list_library_catalog() -> str:
    """List all curated landmark papers, arXiv IDs, and cloned reproduction repos."""
    cat_file = LIB_ROOT / "catalog.json"
    if not cat_file.exists():
        return f"Catalog not found at {cat_file}. Run Stage 13 first."
    catalog = json.loads(cat_file.read_text())
    repos = sorted(p.name for p in (LIB_ROOT / "repos").iterdir() if p.is_dir())
    lines = ["=== CURATED LANDMARK PAPERS ==="]
    lines += [f"- {c['arxiv_id']} ({c['published']}): {c['title']} -> {c['latex_dir']}" for c in catalog]
    lines += [f"\n=== CLONED REPRO REPOS ({LIB_ROOT}/repos) ==="]
    lines += [f"- {r}" for r in repos]
    return "\n".join(lines)


@mcp.tool()
def search_conferences(query: str, venue_filter: str = "", year_min: int = 1987, top_k: int = 8) -> str:
    """Semantic search over the complete offline NeurIPS (1987-2026) & ICLR (2013-2026) archive (~56.5K papers + local GitHub paths)."""
    _log_mcp("search_conferences", f"query={query!r} venue={venue_filter!r} year>={year_min} top_k={top_k}")
    client = _get_client()
    col = "iclr_neurips_2022_2026"
    if not client.collection_exists(col):
        return "Conference index not built yet. Run Stage 18 (STAGE_ICLR_NEURIPS_ARCHIVE=1) first."
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    hits = client.query_points(collection_name=col, query=vec, limit=max(top_k * 3, 24)).points
    vf = venue_filter.lower().strip()
    out = []
    for h in hits:
        p = h.payload
        if int(p.get("year", 0)) < year_min:
            continue
        if vf and vf not in str(p.get("venue", "")).lower():
            continue
        repos = ", ".join(p.get("local_repos", [])[:3]) or "none"
        out.append(
            f"[{p.get('venue')} {p.get('year')} | {p.get('decision', '')} | score={h.score:.3f}]\n"
            f"Title: {p.get('title')}\n"
            f"PDF: {p.get('pdf_path', 'n/a')} | Local Repos: {repos}\n"
            f"{p.get('text', '')[:1200]}\n---"
        )
        if len(out) >= top_k:
            break
    return "\n".join(out) if out else f"No matching conference papers for '{query}'."


@mcp.tool()
def conference_vault_stats() -> str:
    """Return offline counts of harvested ICLR/NeurIPS 2022-2026 papers, PDFs, and cloned GitHub repos."""
    db_path = CONFERENCES_DIR / "manifest.sqlite"
    if not db_path.exists():
        return f"Conference manifest DB not found at {db_path}. Run Stage 18 first."
    conn = sqlite3.connect(str(db_path))
    rows = conn.execute(
        "SELECT venue, year, COUNT(*), SUM(pdf_downloaded) FROM papers GROUP BY venue, year ORDER BY venue, year"
    ).fetchall()
    repo_stats = conn.execute(
        "SELECT status, COUNT(*) FROM repos GROUP BY status ORDER BY status"
    ).fetchall()
    conn.close()
    lines = ["=== FULL-HISTORY NEURIPS (1987-2026) & ICLR (2013-2026) HARVESTED PAPERS ==="]
    total_p, total_pdf = 0, 0
    for venue, yr, cnt, pdfs in rows:
        pdfs = pdfs or 0
        total_p += cnt
        total_pdf += pdfs
        lines.append(f"- {venue} {yr}: {cnt} papers ({pdfs} PDFs on HDD)")
    lines.append(f"TOTAL: {total_p} papers | {total_pdf} PDFs")
    lines.append("\n=== LOCAL GITHUB REPOSITORIES ===")
    for status, cnt in repo_stats:
        lines.append(f"- {status}: {cnt}")
    return "\n".join(lines)


@mcp.tool()
def search_arxiv_domains(query: str, category: str = "", year_min: int = 1991, top_k: int = 8) -> str:
    """Semantic search over the full-history (1991-2026) 43-category arXiv vault (36 core math/physics/OA/operads/TQFT/AQFT/topos/model-theory/materials/analysis/topo/NT/SP/prob/stats/opt/logic + 7 extended: gr-qc, hep-ph, math.CO, math.AC, math.GR, cs.LG, stat.ML)."""
    _log_mcp("search_arxiv_domains", f"query={query!r} cat={category!r} year>={year_min} top_k={top_k}")
    from qdrant_client.models import FieldCondition, Filter, MatchValue, Range

    client = _get_client()
    col = "arxiv_qft_ag_hott_2012_2026"
    if not client.collection_exists(col):
        return "arXiv domain index not built yet. Run Stage 20 (STAGE_PHYSICS_MATH_ARCHIVE=1) first."
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    must = [FieldCondition(key="year", range=Range(gte=year_min))]
    cat = category.strip()
    if cat:
        must.append(FieldCondition(key="primary_category", match=MatchValue(value=cat)))
    hits = client.query_points(
        collection_name=col,
        query=vec,
        query_filter=Filter(must=must),
        limit=top_k,
    ).points
    out = []
    for h in hits:
        p = h.payload
        out.append(
            f"[arXiv:{p.get('arxiv_id')} | {p.get('primary_category')} ({p.get('year')}) | score={h.score:.3f}]\n"
            f"Title: {p.get('title')}\n"
            f"PDF: {p.get('pdf_path', 'n/a')} | LaTeX Parquet: {p.get('latex_parquet', 'n/a')}\n"
            f"{p.get('text', '')[:1200]}\n---"
        )
    return "\n".join(out) if out else f"No matching papers for '{query}'."


@mcp.tool()
def arxiv_domains_stats() -> str:
    """Return offline counts of the 15-year 36-category arXiv math/physics/OA/operads/TQFT/AQFT/topos/model-theory/materials/analysis/topo/NT/SP/prob/stats/opt/logic vault."""
    db_path = ARXIV_DOMAINS_DIR / "manifest.sqlite"
    if not db_path.exists():
        return f"arXiv domains manifest DB not found at {db_path}. Run Stage 20 first."
    conn = sqlite3.connect(str(db_path))
    rows = conn.execute(
        "SELECT primary_category, COUNT(*), SUM(pdf_downloaded), SUM(has_latex) "
        "FROM papers GROUP BY primary_category ORDER BY COUNT(*) DESC"
    ).fetchall()
    conn.close()
    lines = ["=== FULL-HISTORY (1991-2026) ARXIV 43-CATEGORY MATH / PHYSICS / ML / THEORY VAULT ==="]
    tp = tpdf = ttex = 0
    for cat, cnt, pdfs, texs in rows:
        pdfs = pdfs or 0
        texs = texs or 0
        tp += cnt
        tpdf += pdfs
        ttex += texs
        lines.append(f"- {cat:12s}: {cnt:7,d} papers | {pdfs:7,d} PDFs | {texs:7,d} w/ LaTeX Parquet")
    lines.append(f"TOTAL        : {tp:7,d} papers | {tpdf:7,d} PDFs | {ttex:7,d} w/ LaTeX Parquet")
    return "\n".join(lines)


@mcp.tool()
def read_arxiv_latex(arxiv_id: str, section_query: str = "", max_chars: int = 24000) -> str:
    """Read exact raw LaTeX source (equations, theorems, proofs) for an arXiv ID from local ZSTD Parquet on 12 TB HDD."""
    import duckdb

    clean_id = re.sub(r"v\d+$", "", arxiv_id.strip().replace("arXiv:", ""))
    db_path = ARXIV_DOMAINS_DIR / "manifest.sqlite"
    if not db_path.exists():
        return f"Manifest DB missing at {db_path}. Run Stage 20 first."

    conn = sqlite3.connect(str(db_path))
    row = conn.execute(
        "SELECT title, primary_category, year, latex_parquet, pdf_path FROM papers WHERE arxiv_id = ?",
        (clean_id,),
    ).fetchone()
    conn.close()
    if not row:
        return f"arXiv ID '{clean_id}' not found in {db_path}."
    title, pcat, year, pq_path, pdf_path = row
    if not pq_path or not Path(pq_path).exists():
        return (
            f"No local LaTeX Parquet cached for {clean_id} ({title}). "
            f"Use read_paper_pdf on '{pdf_path}' instead."
        )

    dcon = duckdb.connect()
    cols = [r[0] for r in dcon.execute(f"DESCRIBE SELECT * FROM read_parquet('{pq_path}')").fetchall()]
    col_map = {c.lower(): c for c in cols}
    id_c = col_map.get("arxiv_id") or col_map.get("id") or col_map.get("paper_id")
    tex_c = (
        col_map.get("latex")
        or col_map.get("source")
        or col_map.get("text")
        or col_map.get("content")
        or col_map.get("tex")
    )
    if not id_c or not tex_c:
        return f"Unexpected columns in {pq_path}: {cols}"

    res = dcon.execute(
        f"SELECT \"{tex_c}\" FROM read_parquet('{pq_path}') "
        f"WHERE replace(regexp_replace(CAST(\"{id_c}\" AS VARCHAR), 'v[0-9]+$', ''), '_', '/') = ? "
        f"   OR regexp_replace(CAST(\"{id_c}\" AS VARCHAR), 'v[0-9]+$', '') = ? LIMIT 1",
        [clean_id, clean_id],
    ).fetchone()
    dcon.close()
    if not res or not res[0]:
        return f"LaTeX row empty for {clean_id}; fall back to read_paper_pdf('{pdf_path}')."

    tex = str(res[0])
    header = f"[arXiv:{clean_id} | {pcat} ({year}) | {title} | len={len(tex):,d} chars]\n"
    sq = section_query.strip().lower()
    if sq:
        pos = tex.lower().find(sq)
        if pos != -1:
            start = max(0, pos - 1200)
            snippet = tex[start : start + max_chars]
            return f"{header}[Matched '{section_query}' at offset {pos:,d}]\n{snippet}"
        return f"{header}[Keyword '{section_query}' not found; showing opening]\n{tex[:max_chars]}"
    return f"{header}{tex[:max_chars]}"


@mcp.tool()
def read_paper_pdf(pdf_path: str, start_page: int = 1, end_page: int = 6, max_chars: int = 24000) -> str:
    """Extract readable text from pages [start_page..end_page] (1-indexed) of any local conference or arXiv PDF."""
    import fitz

    p = Path(pdf_path)
    if not _is_allowed_local_path(p):
        return f"Access denied: '{pdf_path}' is outside allowed lab directories ({SSD_ROOT}, {DATA_ROOT})."
    if not p.exists() or p.suffix.lower() != ".pdf":
        return f"PDF not found at '{pdf_path}'."

    doc = fitz.open(str(p))
    total_pages = len(doc)
    s = max(1, start_page)
    e = min(total_pages, max(s, end_page))
    chunks = [f"[PDF: {p.name} | pages {s}-{e} of {total_pages}]"]
    total_len = 0
    for pg in range(s - 1, e):
        page_txt = doc[pg].get_text()
        block = f"\n--- Page {pg + 1} ---\n{page_txt}"
        if total_len + len(block) > max_chars:
            chunks.append(block[: max(0, max_chars - total_len)] + "\n...[truncated]...")
            break
        chunks.append(block)
        total_len += len(block)
    doc.close()
    return "\n".join(chunks)


@mcp.tool()
def search_lean_vault(query: str, repo_filter: str = "", top_k: int = 8) -> str:
    """Semantic search over all ~55+ local Lean 4 formalization repos (theorems, lemmas, defs, structures, file paths & line numbers)."""
    _log_mcp("search_lean_vault", f"query={query!r} repo={repo_filter!r} top_k={top_k}")
    from qdrant_client.models import FieldCondition, Filter, MatchValue

    client = _get_client()
    col = "lean4_formal_vault"
    if not client.collection_exists(col):
        return f"Collection '{col}' not built yet. Run: conda run -n lab-library-mcp python {LIB_ROOT}/index_lean_vault.py"
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    qfilter = None
    rf = repo_filter.strip()
    if rf:
        qfilter = Filter(must=[FieldCondition(key="repo", match=MatchValue(value=rf))])
    hits = client.query_points(collection_name=col, query=vec, query_filter=qfilter, limit=top_k).points
    out = []
    for h in hits:
        p = h.payload
        out.append(
            f"[{p.get('repo')} | {p.get('kind')} {p.get('name')} | {p.get('file_path')}:{p.get('line')} | score={h.score:.3f}]\n"
            f"{p.get('text', '')[:1200]}\n---"
        )
    return "\n".join(out) if out else f"No matching Lean 4 declarations for '{query}'."


@mcp.tool()
def list_lean_vaults() -> str:
    """List all installed local Lean 4 formalization repositories across Tier-1 (SSD prebuilt) and Tier-2 (HDD domain vaults)."""
    lean_root = Path(os.environ.get("LEAN_ROOT", str(SSD_ROOT / "lean")))
    t1 = lean_root / "libraries"
    t2 = Path(os.environ.get("LEAN_DOMAIN_VAULTS_HDD", str(DATA_ROOT / "lean/domain-vaults")))
    lines = ["=== TIER 1 LEAN 4 VAULTS (PREBUILT ON 2 TB SSD) ==="]
    if t1.exists():
        lines += [f"- {p.name} -> {p}" for p in sorted(t1.iterdir()) if p.is_dir()]
    lines.append("\n=== TIER 2 LEAN 4 DOMAIN VAULTS (12 TB HDD, SEARCHABLE VIA search_lean_vault) ===")
    if t2.exists():
        lines += [f"- {p.name} -> {p}" for p in sorted(t2.iterdir()) if p.is_dir()]
    return "\n".join(lines)


@mcp.tool()
def search_books(query: str, source_tier: str = "", domain: str = "", top_k: int = 8) -> str:
    """Semantic search across all open-access AND personal scientific books (PDF/EPUB/Markdown/LaTeX) indexed in Qdrant."""
    _log_mcp("search_books", f"query={query!r} tier={source_tier!r} domain={domain!r} top_k={top_k}")
    from qdrant_client.models import FieldCondition, Filter, MatchValue

    client = _get_client()
    col = "scientific_books_library"
    if not client.collection_exists(col):
        return (
            "Collection 'scientific_books_library' not built yet. "
            "Drop your books into /srv/lab/books/personal/ and run Stage 24 or /srv/lab/scripts/index-personal-books.sh."
        )
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    must = []
    if source_tier.strip():
        must.append(FieldCondition(key="source_tier", match=MatchValue(value=source_tier.strip())))
    if domain.strip():
        must.append(FieldCondition(key="domain", match=MatchValue(value=domain.strip())))
    qfilter = Filter(must=must) if must else None
    hits = client.query_points(collection_name=col, query=vec, query_filter=qfilter, limit=top_k).points
    out = []
    for h in hits:
        p = h.payload
        pg_info = f"pp. {p.get('page_start', '?')}-{p.get('page_end', '?')}" if p.get("page_start") else f"chunk {p.get('chunk_idx', 0)}"
        out.append(
            f"[{p.get('source_tier', 'book')} | {p.get('domain', '')} | {p.get('book_title', '')} | {pg_info} | score={h.score:.3f}]\n"
            f"Path: {p.get('file_path', 'n/a')}\n"
            f"{p.get('text', '')[:1400]}\n---"
        )
    return "\n".join(out) if out else f"No matching book passages for '{query}'."


@mcp.tool()
def list_books(source_tier: str = "", filter_term: str = "") -> str:
    """List all indexed open-access and personal scientific books stored on the 12 TB HDD."""
    state_db = LIB_ROOT / "index_state.sqlite"
    if not state_db.exists():
        return f"Book index DB not found at {state_db}. Run Stage 24 or /srv/lab/scripts/index-personal-books.sh first."
    conn = sqlite3.connect(str(state_db))
    tbl_ok = conn.execute(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='books_done'"
    ).fetchone()
    if not tbl_ok:
        conn.close()
        return "No books indexed yet. Run Stage 24 or /srv/lab/scripts/index-personal-books.sh."
    rows = conn.execute(
        "SELECT source_tier, domain, book_title, page_count, chunk_count, file_path "
        "FROM books_done ORDER BY source_tier, domain, book_title"
    ).fetchall()
    conn.close()
    st_f = source_tier.strip().lower()
    ft = filter_term.strip().lower()
    lines = ["=== INDEXED SCIENTIFIC BOOKS (OPEN-ACCESS + PERSONAL) ==="]
    shown = 0
    for tier, dom, title, pages, chunks, fpath in rows:
        if st_f and st_f != str(tier).lower():
            continue
        if ft and ft not in str(title).lower() and ft not in str(dom).lower() and ft not in str(fpath).lower():
            continue
        lines.append(f"- [{tier}/{dom}] {title} ({pages} pages, {chunks} chunks) -> {fpath}")
        shown += 1
    lines.append(f"TOTAL SHOWN: {shown} book(s)")
    return "\n".join(lines)


@mcp.tool()
def read_book_pages(book_path: str, start_page: int = 1, end_page: int = 8, max_chars: int = 24000) -> str:
    """Read exact pages [start_page..end_page] (1-indexed) from any local PDF, EPUB, Markdown, or text book."""
    import fitz

    p = Path(book_path)
    if not _is_allowed_local_path(p):
        return f"Access denied: '{book_path}' is outside allowed lab directories ({SSD_ROOT}, {DATA_ROOT})."
    if not p.exists():
        return f"Book not found at '{book_path}'."

    ext = p.suffix.lower()
    if ext in {".pdf", ".epub", ".xps", ".fb2"}:
        doc = fitz.open(str(p))
        total_pages = len(doc)
        s = max(1, start_page)
        e = min(total_pages, max(s, end_page))
        chunks = [f"[Book: {p.name} | pages {s}-{e} of {total_pages}]"]
        total_len = 0
        for pg in range(s - 1, e):
            page_txt = doc[pg].get_text()
            block = f"\n--- Page {pg + 1} ---\n{page_txt}"
            if total_len + len(block) > max_chars:
                chunks.append(block[: max(0, max_chars - total_len)] + "\n...[truncated]...")
                break
            chunks.append(block)
            total_len += len(block)
        doc.close()
        return "\n".join(chunks)

    raw = p.read_text(encoding="utf-8", errors="ignore")
    offset = max(0, (start_page - 1) * 3000)
    return f"[Book: {p.name} | chars {offset}-{offset + max_chars} of {len(raw):,d}]\n" + raw[offset : offset + max_chars]


if __name__ == "__main__":
    mcp.run()
PYEOF
fi


  # Live Color-Coded Agent Reasoning & Tool-Call Trace Proxy (127.0.0.1:8081 -> llama-server :8080)
  # Streams NemoChonk's <think> / reasoning_content, MCP tool_calls, and answers live to your terminal
  # AND records structured JSONL trajectories to /mnt/lab-hdd/lab-data/archives/rollouts/
  cat << 'PYEOF' > "$SSD_ROOT/agents/mcp_servers/llm_trace_proxy.py"
#!/usr/bin/env python3
"""
Zero-dependency loopback HTTP proxy (127.0.0.1:8081 -> llama-server 127.0.0.1:8080).
Streams live color-coded reasoning_content, tool_calls, and assistant output to stdout,
and archives every full turn as JSONL under $ARCHIVE_DIR/rollouts/.
"""
import http.client
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

LISTEN_HOST = os.environ.get("TRACE_PROXY_HOST", "127.0.0.1")
LISTEN_PORT = int(os.environ.get("TRACE_PROXY_PORT", "8081"))
UPSTREAM_URL = urlparse(os.environ.get("TRACE_UPSTREAM_URL", "http://127.0.0.1:8080"))
ROLLOUT_DIR = Path(os.environ.get("ARCHIVE_DIR", "/mnt/lab-hdd/lab-data/archives")) / "rollouts"

C_RESET = "\033[0m"
C_DIM = "\033[2m"
C_CYAN = "\033[36m"
C_YELLOW = "\033[33m"
C_GREEN = "\033[32m"
C_MAGENTA = "\033[35m"


def ts() -> str:
    return time.strftime("%H:%M:%S")


def record_rollout(entry: dict) -> None:
    try:
        ROLLOUT_DIR.mkdir(parents=True, exist_ok=True)
        out = ROLLOUT_DIR / f"agent_traces_{time.strftime('%Y-%m-%d')}.jsonl"
        with open(out, "a", encoding="utf-8") as f:
            f.write(json.dumps(entry, ensure_ascii=False) + "\n")
    except Exception:
        pass


class TraceProxyHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):
        return  # Keep terminal clean for live reasoning stream

    def _forward(self, method: str) -> None:
        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length > 0 else b""
        req_json = None
        if body and "/chat/completions" in self.path:
            try:
                req_json = json.loads(body.decode("utf-8", errors="ignore"))
                msgs = req_json.get("messages") or []
                last_msg = msgs[-1] if msgs else {}
                role = last_msg.get("role", "?")
                preview = str(last_msg.get("content", ""))[:220].replace("\n", " ")
                n_tools = len(req_json.get("tools") or [])
                print(
                    f"\n{C_CYAN}━━━ [{ts()}] REQUEST {method} {self.path} | model={req_json.get('model')} "
                    f"| msgs={len(msgs)} | tools={n_tools} | last={role}: {preview}{C_RESET}",
                    flush=True,
                )
            except Exception:
                pass

        conn = http.client.HTTPConnection(UPSTREAM_URL.hostname, UPSTREAM_URL.port or 8080, timeout=600)
        fwd_headers = {
            k: v for k, v in self.headers.items()
            if k.lower() not in {"host", "content-length", "transfer-encoding", "connection"}
        }
        if body:
            fwd_headers["Content-Length"] = str(len(body))
        conn.request(method, self.path, body=body if body else None, headers=fwd_headers)
        resp = conn.getresponse()

        self.send_response(resp.status, resp.reason)
        is_sse = "text/event-stream" in (resp.getheader("Content-Type") or "").lower()
        for k, v in resp.getheaders():
            if k.lower() in {"transfer-encoding", "connection"}:
                continue
            if is_sse and k.lower() == "content-length":
                continue
            self.send_header(k, v)
        if is_sse:
            self.send_header("Connection", "close")
        self.end_headers()

        t0 = time.time()
        reasoning_buf = []
        content_buf = []
        tool_buf = {}

        if is_sse:
            mode = None
            while True:
                line = resp.readline()
                if not line:
                    break
                self.wfile.write(line)
                self.wfile.flush()
                if not line.startswith(b"data: "):
                    continue
                payload = line[6:].strip()
                if payload == b"[DONE]":
                    break
                try:
                    ev = json.loads(payload.decode("utf-8", errors="ignore"))
                    delta = (ev.get("choices") or [{}])[0].get("delta") or {}
                    rc = delta.get("reasoning_content") or delta.get("reasoning")
                    if rc:
                        if mode != "think":
                            sys.stdout.write(f"\n{C_YELLOW}[THINK] {C_DIM}")
                            mode = "think"
                        sys.stdout.write(rc)
                        sys.stdout.flush()
                        reasoning_buf.append(rc)
                    for tc in delta.get("tool_calls") or []:
                        idx = tc.get("index", 0)
                        slot = tool_buf.setdefault(idx, {"name": "", "arguments": ""})
                        fn = tc.get("function") or {}
                        if fn.get("name"):
                            slot["name"] += fn["name"]
                        if fn.get("arguments"):
                            slot["arguments"] += fn["arguments"]
                    ct = delta.get("content")
                    if ct:
                        if mode != "answer":
                            sys.stdout.write(f"{C_RESET}\n{C_GREEN}[ANSWER]{C_RESET} ")
                            mode = "answer"
                        sys.stdout.write(ct)
                        sys.stdout.flush()
                        content_buf.append(ct)
                except Exception:
                    pass
            if tool_buf:
                for idx in sorted(tool_buf):
                    tc = tool_buf[idx]
                    print(
                        f"{C_RESET}\n{C_MAGENTA}[TOOL CALL #{idx}] {tc['name']}({tc['arguments'][:300]}){C_RESET}",
                        flush=True,
                    )
            print(f"{C_RESET}\n{C_DIM}--- [{ts()}] Turn finished in {time.time()-t0:.1f}s ---{C_RESET}", flush=True)
        else:
            raw = resp.read()
            self.wfile.write(raw)
            self.wfile.flush()
            if req_json is not None:
                try:
                    obj = json.loads(raw.decode("utf-8", errors="ignore"))
                    msg = (obj.get("choices") or [{}])[0].get("message") or {}
                    if msg.get("reasoning_content"):
                        reasoning_buf.append(msg["reasoning_content"])
                        print(f"{C_YELLOW}[THINK]{C_RESET} {msg['reasoning_content'][:600]}", flush=True)
                    if msg.get("tool_calls"):
                        for tc in msg["tool_calls"]:
                            fn = tc.get("function") or {}
                            print(f"{C_MAGENTA}[TOOL CALL] {fn.get('name')}({str(fn.get('arguments'))[:260]}){C_RESET}", flush=True)
                    if msg.get("content"):
                        content_buf.append(msg["content"])
                        print(f"{C_GREEN}[ANSWER]{C_RESET} {msg['content'][:600]}", flush=True)
                except Exception:
                    pass

        if req_json is not None:
            record_rollout({
                "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S"),
                "elapsed_s": round(time.time() - t0, 2),
                "model": req_json.get("model"),
                "reasoning": "".join(reasoning_buf),
                "tool_calls": list(tool_buf.values()),
                "content": "".join(content_buf),
            })
        conn.close()

    def do_GET(self):
        self._forward("GET")

    def do_POST(self):
        self._forward("POST")


if __name__ == "__main__":
    print(f"[{ts()}] Off-Grid Agent Live Trace Proxy listening on http://{LISTEN_HOST}:{LISTEN_PORT}/v1 -> {UPSTREAM_URL.geturl()}", flush=True)
    print(f"[{ts()}] Archiving structured JSONL trajectories -> {ROLLOUT_DIR}", flush=True)
    ThreadingHTTPServer((LISTEN_HOST, LISTEN_PORT), TraceProxyHandler).serve_forever()
PYEOF

  cat << EOF > "$SSD_ROOT/scripts/watch-agent-live.sh"
#!/usr/bin/env bash
set -euo pipefail
# Launches the live color-coded reasoning/tool-call trace proxy (:8081 -> :8080)
# and streams MCP tool activity + Qdrant hits in real time.
# In Kilo Code, pick provider 'local-llama-traced' to route through :8081!
mkdir -p "$SSD_ROOT/workspace/logs" "$ARCHIVE_DIR/rollouts"
touch "$SSD_ROOT/workspace/logs/mcp_activity.log"

echo ">>> Streaming MCP activity log ($SSD_ROOT/workspace/logs/mcp_activity.log) in background..."
tail -n 0 -f "$SSD_ROOT/workspace/logs/mcp_activity.log" &
TAIL_PID=\$!
trap 'kill "\$TAIL_PID" 2>/dev/null || true' EXIT

echo ">>> Starting Live Agent Reasoning & Tool-Call Trace Proxy (http://127.0.0.1:8081/v1 -> :8080)..."
ARCHIVE_DIR="$ARCHIVE_DIR" PYTHONUNBUFFERED=1 "$SSD_ROOT/envs/agents/bin/python" -u "$SSD_ROOT/agents/mcp_servers/llm_trace_proxy.py"
EOF
  chmod +x "$SSD_ROOT/scripts/watch-agent-live.sh"

# ==============================================================================
# STAGE 14: UNIFIED KILO CODE CONFIG, 5 CUSTOM MODES, AGENTS.MD & AIR-GAP SEAL
# ==============================================================================
if [[ "$STAGE_KILO_UNIFIED_CONFIG" -eq 1 ]]; then
  echo ">>> [Stage 14/20] Writing unified Kilo Code config (all 7 local MCPs + 5 modes) & air-gap seal..."

  REPL_BIN="$LEAN_ROOT/master-workspace/.lake/packages/REPL/.lake/build/bin/repl"
  [[ -x "$REPL_BIN" ]] || REPL_BIN="$LEAN_ROOT/master-workspace/.lake/packages/repl/.lake/build/bin/repl"
  mkdir -p "$HOME/.config/kilo"

  # 14A. Official Global Kilo Code Config (~/.config/kilo/kilo.jsonc — shared by VS Code extension & CLI)
  # Includes proper @ai-sdk/openai-compatible options, tool_call:true, limit:{context,output}, and Profiles A & B!
  cat << EOF > "$HOME/.config/kilo/kilo.jsonc"
{
  // Tier 1 Always-On Global Core (Keeps tool schema lean for 131K local models)
  // Workspace-specific MCP servers live in .kilo/kilo.jsonc (Lean workspace & ML workspace)
  "provider": {
    "local-llama": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Local llama.cpp (2x R9700 64GB VRAM + 96GB RAM)",
      "options": {
        "baseURL": "http://127.0.0.1:8080/v1",
        "apiKey": "offline-local-key"
      },
      "models": {
        "nemochonk-95b-profile-a": {
          "name": "NemoChonk 95B — Profile A (UD-Q4_K_XL, 100% 64GB VRAM)",
          "tool_call": true,
          "reasoning": true,
          "limit": { "context": 131072, "output": 32768 }
        },
        "nemochonk-95b-profile-b": {
          "name": "NemoChonk 95B — Profile B (UD-Q8_K_XL + Vision + RAM Offload)",
          "tool_call": true,
          "reasoning": true,
          "attachment": true,
          "limit": { "context": 131072, "output": 32768 }
        },
        "qwen3-coder-next": {
          "name": "Qwen3-Coder-Next (UD-Q4_K_XL, 64GB VRAM)",
          "tool_call": true,
          "limit": { "context": 131072, "output": 32768 }
        }
      }
    },
    "local-llama-traced": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Local llama.cpp LIVE VERBOSE TRACE (:8081 -> :8080)",
      "options": {
        "baseURL": "http://127.0.0.1:8081/v1",
        "apiKey": "offline-local-key"
      },
      "models": {
        "nemochonk-95b-profile-a": {
          "name": "NemoChonk 95B — Profile A [LIVE TRACE]",
          "tool_call": true,
          "reasoning": true,
          "limit": { "context": 131072, "output": 32768 }
        },
        "nemochonk-95b-profile-b": {
          "name": "NemoChonk 95B — Profile B [LIVE TRACE + Vision]",
          "tool_call": true,
          "reasoning": true,
          "attachment": true,
          "limit": { "context": 131072, "output": 32768 }
        }
      }
    }
  },
  "mcp": {
    "offgrid-lab-tools": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/agents/bin/python", "$SSD_ROOT/agents/mcp_servers/lab_tools_mcp.py"],
      "environment": {
        "SSD_ROOT": "$SSD_ROOT",
        "HDD_MOUNT": "$HDD_MOUNT",
        "DATA_ROOT": "$DATA_ROOT",
        "STORAGE_PROFILE": "$STORAGE_PROFILE",
        "GPU_VENDOR": "$GPU_VENDOR",
        "AMD_GFX_TARGET": "$AMD_GFX_TARGET",
        "ELAN_HOME": "$ELAN_HOME",
        "PATH": "$TOOLCHAINS_ROOT/bin:$ELAN_HOME/bin:$HASKELL_ROOT/.ghcup/bin:$CABAL_DIR/bin:/usr/local/bin:/usr/bin:/bin"
      },
      "enabled": true,
      "timeout": 15000
    },
    "serena": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/serena-mcp/bin/serena", "start-mcp-server", "--context", "ide", "--project-from-cwd", "--open-web-dashboard", "false"],
      "environment": {
        "PATH": "$TOOLCHAINS_ROOT/bin:$ANACONDA_DIR/envs/lab-rocm-torch/bin:$HASKELL_ROOT/.ghcup/bin:$CABAL_DIR/bin:$CARGO_HOME/bin:/usr/local/bin:/usr/bin:/bin"
      },
      "enabled": true,
      "timeout": 30000
    },
    "local-research-library": {
      "type": "local",
      "command": ["$ANACONDA_DIR/envs/lab-library-mcp/bin/python", "$SSD_ROOT/agents/mcp_servers/research_library_mcp.py"],
      "environment": {
        "SSD_ROOT": "$SSD_ROOT",
        "DATA_ROOT": "$DATA_ROOT",
        "LIB_ROOT": "$LIB_ROOT",
        "MODELS_DIR": "$MODELS_DIR",
        "CONFERENCES_DIR": "$CONFERENCES_DIR",
        "ARXIV_DOMAINS_DIR": "$ARXIV_DOMAINS_DIR",
        "BOOKS_DIR": "$BOOKS_DIR",
        "LEAN_ROOT": "$LEAN_ROOT",
        "LEAN_DOMAIN_VAULTS_HDD": "$LEAN_DOMAIN_VAULTS_HDD",
        "QDRANT_URL": "$QDRANT_URL",
        "RESEARCH_MCP_DEVICE": "cpu"
      },
      "enabled": true,
      "timeout": 60000
    },
    "local-docs-mcp": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/agents/bin/python", "$SSD_ROOT/agents/mcp_servers/local_docs_mcp.py"],
      "environment": {
        "KIWIX_URL": "http://127.0.0.1:8088",
        "DEVDOCS_URL": "http://127.0.0.1:9292"
      },
      "enabled": true,
      "timeout": 15000
    },
    "memory": {
      "type": "local",
      "command": ["npx", "--offline", "@modelcontextprotocol/server-memory"],
      "enabled": true,
      "timeout": 15000
    },
    "sequential-thinking": {
      "type": "local",
      "command": ["npx", "--offline", "@modelcontextprotocol/server-sequential-thinking"],
      "enabled": true,
      "timeout": 15000
    }
  }
}
EOF

  # 14B. Tier 2 Workspace MCPs for Lean 4 Master Workspace (.kilo/kilo.jsonc + legacy .kilocode/mcp.json + .vscode/mcp.json)
  mkdir -p "$LEAN_ROOT/master-workspace/.kilo" "$LEAN_ROOT/master-workspace/.kilocode" "$LEAN_ROOT/master-workspace/.vscode"
  cat << EOF > "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc"
{
  "mcp": {
    "lean-lsp": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/lean-mcp/bin/lean-lsp-mcp", "--loogle-local"],
      "environment": {
        "ELAN_HOME": "$ELAN_HOME",
        "PATH": "$ELAN_HOME/bin:/usr/local/bin:/usr/bin:/bin",
        "LEAN_PROJECT_PATH": "$LEAN_ROOT/master-workspace",
        "LEAN_LOG_LEVEL": "INFO",
        "LEAN_REPL": "true",
        "LEAN_REPL_PATH": "$REPL_BIN",
        "LEAN_LOOGLE_LOCAL": "true",
        "LEAN_LOOGLE_LOCAL_ONLY": "true",
        "LEAN_LOOGLE_CACHE_DIR": "$LEAN_ROOT/loogle-cache",
        "LEAN_MCP_DISABLED_TOOLS": "lean_leansearch,lean_leanfinder,lean_hammer_premise"
      },
      "enabled": true,
      "timeout": 60000
    },
    "lean-explore-local": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/lean-mcp/bin/lean-explore", "mcp", "serve", "--backend", "local"],
      "enabled": true,
      "timeout": 30000
    }
  }
}
EOF

  cat << EOF > "$LEAN_ROOT/master-workspace/.kilocode/mcp.json"
{
  "mcpServers": {
    "lean-lsp": {
      "command": "$SSD_ROOT/envs/lean-mcp/bin/lean-lsp-mcp",
      "args": ["--loogle-local"],
      "env": {
        "ELAN_HOME": "$ELAN_HOME",
        "PATH": "$ELAN_HOME/bin:/usr/local/bin:/usr/bin:/bin",
        "LEAN_PROJECT_PATH": "$LEAN_ROOT/master-workspace",
        "LEAN_LOG_LEVEL": "INFO",
        "LEAN_REPL": "true",
        "LEAN_REPL_PATH": "$REPL_BIN",
        "LEAN_LOOGLE_LOCAL": "true",
        "LEAN_LOOGLE_LOCAL_ONLY": "true",
        "LEAN_LOOGLE_CACHE_DIR": "$LEAN_ROOT/loogle-cache",
        "LEAN_MCP_DISABLED_TOOLS": "lean_leansearch,lean_leanfinder,lean_hammer_premise"
      }
    },
    "lean-explore-local": {
      "command": "$SSD_ROOT/envs/lean-mcp/bin/lean-explore",
      "args": ["mcp", "serve", "--backend", "local"]
    }
  }
}
EOF

  cat << EOF > "$LEAN_ROOT/master-workspace/.vscode/mcp.json"
{
  "servers": {
    "lean-lsp": {
      "type": "stdio",
      "command": "$SSD_ROOT/envs/lean-mcp/bin/lean-lsp-mcp",
      "args": ["--loogle-local"],
      "env": {
        "ELAN_HOME": "$ELAN_HOME",
        "PATH": "$ELAN_HOME/bin:/usr/local/bin:/usr/bin:/bin",
        "LEAN_PROJECT_PATH": "$LEAN_ROOT/master-workspace",
        "LEAN_LOG_LEVEL": "INFO",
        "LEAN_REPL": "true",
        "LEAN_REPL_PATH": "$REPL_BIN",
        "LEAN_LOOGLE_LOCAL": "true",
        "LEAN_LOOGLE_LOCAL_ONLY": "true",
        "LEAN_LOOGLE_CACHE_DIR": "$LEAN_ROOT/loogle-cache",
        "LEAN_MCP_DISABLED_TOOLS": "lean_leansearch,lean_leanfinder,lean_hammer_premise"
      }
    },
    "lean-explore-local": {
      "type": "stdio",
      "command": "$SSD_ROOT/envs/lean-mcp/bin/lean-explore",
      "args": ["mcp", "serve", "--backend", "local"]
    }
  }
}
EOF

  # Also stamp workspace-scoped Lean MCP configs directly inside TauCeti vault so opening it in VS Code/Kilo works offline
  if [[ -d "$LEAN_ROOT/libraries/TauCeti" ]]; then
    mkdir -p "$LEAN_ROOT/libraries/TauCeti/.kilo" "$LEAN_ROOT/libraries/TauCeti/.kilocode" "$LEAN_ROOT/libraries/TauCeti/.vscode"
    sed "s|$LEAN_ROOT/master-workspace|$LEAN_ROOT/libraries/TauCeti|g" "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" > "$LEAN_ROOT/libraries/TauCeti/.kilo/kilo.jsonc"
    sed "s|$LEAN_ROOT/master-workspace|$LEAN_ROOT/libraries/TauCeti|g" "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" > "$LEAN_ROOT/libraries/TauCeti/.kilocode/mcp.json"
    sed "s|$LEAN_ROOT/master-workspace|$LEAN_ROOT/libraries/TauCeti|g" "$LEAN_ROOT/master-workspace/.vscode/mcp.json" > "$LEAN_ROOT/libraries/TauCeti/.vscode/mcp.json"
  fi

  # 14C. Tier 2 Workspace MCPs for ML Experiment Workspace (.kilo/kilo.jsonc + legacy .kilocode/mcp.json + .vscode/mcp.json)
  mkdir -p "$SSD_ROOT/workspace/.kilo" "$SSD_ROOT/workspace/.kilocode" "$SSD_ROOT/workspace/.vscode"
  cat << EOF > "$SSD_ROOT/workspace/.kilo/kilo.jsonc"
{
  "mcp": {
    "git-repo": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/agents/bin/mcp-server-git", "--repository", "$SSD_ROOT/workspace"],
      "enabled": true,
      "timeout": 15000
    },
    "mlflow": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/mlflow-mcp/bin/mlflow", "mcp", "run"],
      "environment": {
        "MLFLOW_TRACKING_URI": "sqlite:////$SSD_ROOT/workspace/mlflow.db"
      },
      "enabled": true,
      "timeout": 30000
    },
    "duckdb-datasets": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/agents/bin/mcp-server-motherduck", "--db-path", ":memory:", "--query-timeout", "30"],
      "enabled": true,
      "timeout": 35000
    },
    "jupyter": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/jupyter-mcp/bin/jupyter-mcp-server"],
      "environment": {
        "JUPYTER_URL": "http://127.0.0.1:8888",
        "JUPYTER_TOKEN": "offgrid-lab-token"
      },
      "enabled": true,
      "timeout": 30000
    },
    "qdrant-memory": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/agents/bin/mcp-server-qdrant"],
      "environment": {
        "QDRANT_URL": "$QDRANT_URL",
        "COLLECTION_NAME": "lab_engineering_memory",
        "EMBEDDING_MODEL": "sentence-transformers/all-MiniLM-L6-v2",
        "FASTEMBED_CACHE_PATH": "$FASTEMBED_CACHE_PATH"
      },
      "enabled": true,
      "timeout": 30000
    },
    "sqlite-local": {
      "type": "local",
      "command": ["npx", "--offline", "@modelcontextprotocol/server-sqlite", "--db-path", "$SSD_ROOT/workspace/mlflow.db"],
      "enabled": true,
      "timeout": 15000
    },
    "zotero-local": {
      "type": "local",
      "command": ["$ANACONDA_DIR/envs/lab-library-mcp/bin/zotero-mcp"],
      "environment": { "ZOTERO_LOCAL": "true" },
      "enabled": true,
      "timeout": 20000
    }
  }
}
EOF

  cat << EOF > "$SSD_ROOT/workspace/.kilocode/mcp.json"
{
  "mcpServers": {
    "git-repo": {
      "command": "$SSD_ROOT/envs/agents/bin/mcp-server-git",
      "args": ["--repository", "$SSD_ROOT/workspace"]
    },
    "mlflow": {
      "command": "$SSD_ROOT/envs/mlflow-mcp/bin/mlflow",
      "args": ["mcp", "run"],
      "env": {
        "MLFLOW_TRACKING_URI": "sqlite:////$SSD_ROOT/workspace/mlflow.db"
      }
    },
    "duckdb-datasets": {
      "command": "$SSD_ROOT/envs/agents/bin/mcp-server-motherduck",
      "args": ["--db-path", ":memory:", "--query-timeout", "30"]
    },
    "jupyter": {
      "command": "$SSD_ROOT/envs/jupyter-mcp/bin/jupyter-mcp-server",
      "args": [],
      "env": {
        "JUPYTER_URL": "http://127.0.0.1:8888",
        "JUPYTER_TOKEN": "offgrid-lab-token"
      }
    },
    "qdrant-memory": {
      "command": "$SSD_ROOT/envs/agents/bin/mcp-server-qdrant",
      "args": [],
      "env": {
        "QDRANT_URL": "$QDRANT_URL",
        "COLLECTION_NAME": "lab_engineering_memory",
        "EMBEDDING_MODEL": "sentence-transformers/all-MiniLM-L6-v2",
        "FASTEMBED_CACHE_PATH": "$FASTEMBED_CACHE_PATH"
      }
    },
    "sqlite-local": {
      "command": "npx",
      "args": ["--offline", "@modelcontextprotocol/server-sqlite", "--db-path", "$SSD_ROOT/workspace/mlflow.db"]
    },
    "zotero-local": {
      "command": "$ANACONDA_DIR/envs/lab-library-mcp/bin/zotero-mcp",
      "env": { "ZOTERO_LOCAL": "true" }
    }
  }
}
EOF

  cat << EOF > "$SSD_ROOT/workspace/.vscode/mcp.json"
{
  "servers": {
    "serena": {
      "type": "stdio",
      "command": "$SSD_ROOT/envs/serena-mcp/bin/serena",
      "args": ["start-mcp-server", "--context", "ide", "--project", "$SSD_ROOT/workspace", "--open-web-dashboard", "false"],
      "env": {
        "PATH": "$TOOLCHAINS_ROOT/bin:$ANACONDA_DIR/envs/lab-rocm-torch/bin:$HASKELL_ROOT/.ghcup/bin:$CABAL_DIR/bin:$CARGO_HOME/bin:/usr/local/bin:/usr/bin:/bin"
      }
    },
    "git-repo": {
      "type": "stdio",
      "command": "$SSD_ROOT/envs/agents/bin/mcp-server-git",
      "args": ["--repository", "$SSD_ROOT/workspace"]
    },
    "mlflow": {
      "type": "stdio",
      "command": "$SSD_ROOT/envs/mlflow-mcp/bin/mlflow",
      "args": ["mcp", "run"],
      "env": {
        "MLFLOW_TRACKING_URI": "sqlite:////$SSD_ROOT/workspace/mlflow.db"
      }
    },
    "duckdb-datasets": {
      "type": "stdio",
      "command": "$SSD_ROOT/envs/agents/bin/mcp-server-motherduck",
      "args": ["--db-path", ":memory:", "--query-timeout", "30"]
    },
    "local-research-library": {
      "type": "stdio",
      "command": "$ANACONDA_DIR/envs/lab-library-mcp/bin/python",
      "args": ["$SSD_ROOT/agents/mcp_servers/research_library_mcp.py"],
      "env": {
        "SSD_ROOT": "$SSD_ROOT",
        "DATA_ROOT": "$DATA_ROOT",
        "LIB_ROOT": "$LIB_ROOT",
        "MODELS_DIR": "$MODELS_DIR",
        "CONFERENCES_DIR": "$CONFERENCES_DIR",
        "ARXIV_DOMAINS_DIR": "$ARXIV_DOMAINS_DIR",
        "BOOKS_DIR": "$BOOKS_DIR",
        "LEAN_ROOT": "$LEAN_ROOT",
        "LEAN_DOMAIN_VAULTS_HDD": "$LEAN_DOMAIN_VAULTS_HDD",
        "QDRANT_URL": "$QDRANT_URL",
        "RESEARCH_MCP_DEVICE": "cpu"
      }
    },
    "local-docs-mcp": {
      "type": "stdio",
      "command": "$SSD_ROOT/envs/agents/bin/python",
      "args": ["$SSD_ROOT/agents/mcp_servers/local_docs_mcp.py"],
      "env": {
        "KIWIX_URL": "http://127.0.0.1:8088",
        "DEVDOCS_URL": "http://127.0.0.1:9292"
      }
    }
  }
}
EOF

  # Helper script to stamp any new ML experiment repo with Kilo Code & VS Code offline MCP configs
  cat << EOF > "$SSD_ROOT/scripts/init-experiment-repo.sh"
#!/usr/bin/env bash
set -euo pipefail
REPO_DIR="\${1:?Usage: \$0 /path/to/experiment_repo}"
ABS_REPO="\$(readlink -f "\$REPO_DIR")"
mkdir -p "\$ABS_REPO/.kilo" "\$ABS_REPO/.kilocode" "\$ABS_REPO/.vscode"
cp "$SSD_ROOT/workspace/.kilocodemodes" "\$ABS_REPO/"
cp "$SSD_ROOT/workspace/AGENTS.md" "\$ABS_REPO/"
sed "s|$SSD_ROOT/workspace|\$ABS_REPO|g" "$SSD_ROOT/workspace/.kilo/kilo.jsonc" > "\$ABS_REPO/.kilo/kilo.jsonc"
sed "s|$SSD_ROOT/workspace|\$ABS_REPO|g" "$SSD_ROOT/workspace/.kilocode/mcp.json" > "\$ABS_REPO/.kilocode/mcp.json"
sed "s|$SSD_ROOT/workspace|\$ABS_REPO|g" "$SSD_ROOT/workspace/.vscode/mcp.json" > "\$ABS_REPO/.vscode/mcp.json"
echo ">>> Initialized offline experiment MCP & Kilo Code configs in \$ABS_REPO"
EOF
  chmod +x "$SSD_ROOT/scripts/init-experiment-repo.sh"

  # Automated 3-Hop Offline Smoke Test (Qdrant -> CPU bge-m3 MCP -> llama-server /v1/models)
  cat << EOF > "$SSD_ROOT/scripts/verify-offline-search-stack.sh"
#!/usr/bin/env bash
set -euo pipefail
echo "=== [1/3] Checking Loopback Qdrant Collections ($QDRANT_URL) ==="
curl -fsS "$QDRANT_URL/collections" | jq '.result.collections[].name' || echo "!!! Qdrant not running — start with $SSD_ROOT/scripts/start-local-services.sh"

echo "=== [2/3] Testing research_library_mcp.py (Strict CPU Embedder, 0 GB VRAM) ==="
SSD_ROOT="$SSD_ROOT" DATA_ROOT="$DATA_ROOT" LIB_ROOT="$LIB_ROOT" MODELS_DIR="$MODELS_DIR" \\
CONFERENCES_DIR="$CONFERENCES_DIR" ARXIV_DOMAINS_DIR="$ARXIV_DOMAINS_DIR" \\
QDRANT_URL="$QDRANT_URL" RESEARCH_MCP_DEVICE="cpu" \\
"$ANACONDA_DIR/envs/lab-library-mcp/bin/python" - << 'PYTEST'
import sys
sys.path.insert(0, "$SSD_ROOT/agents/mcp_servers")
import research_library_mcp as m
print("Embedder loaded on init? ->", m._embedder is not None, "(expected False = lazy)")
print(m.conference_vault_stats()[:400])
print(m.arxiv_domains_stats()[:400])
print("Sample curated search:")
print(m.search_papers("GRPO reinforcement learning reasoning", top_k=2)[:500])
print("Embedder device after query ->", m._embedder.device)
PYTEST

echo "=== [3/3] Checking Local llama-server OpenAI Endpoint (http://127.0.0.1:8080/v1/models) ==="
if curl -fsS http://127.0.0.1:8080/v1/models >/dev/null 2>&1; then
  curl -fsS http://127.0.0.1:8080/v1/models | jq '.data[].id'
else
  echo "    [INFO] llama-server not running yet. Launch Profile A or Profile B:"
  echo "      Profile A (64GB VRAM):     $SSD_ROOT/scripts/start-nemochonk-profile-A-vram.sh high"
  echo "      Profile B (Q8+Vision+RAM): $SSD_ROOT/scripts/start-nemochonk-profile-B-q8-offload.sh high"
fi
echo "=== Smoke test finished ==="
EOF
  chmod +x "$SSD_ROOT/scripts/verify-offline-search-stack.sh"

  cat << 'EOF' > "$SSD_ROOT/agents/configs/.kilocodemodes"
{
  "customModes": [
    {
      "slug": "theorist",
      "name": "Architecture Theorist",
      "roleDefinition": "You are a mathematical ML researcher designing post-LLM architectures. Focus on inductive biases, information theory, sample complexity, and gradient dynamics. Verify algebra using sympy_verify / run_lean_check and cross-reference papers via local-research-library.",
      "groups": ["read", "mcp"]
    },
    {
      "slug": "kernel-smith",
      "name": "ROCm/HIP & C++/Triton Kernel Engineer",
      "roleDefinition": "You write high-throughput fused GPU kernels and numerical backends in Triton, HIP/C++, Python (Numba/Cython/nanobind), and Haskell targeting AMD RDNA 4 (gfx1201, 32GB VRAM). Always include numerical equivalence unit tests against fp64/fp32 references and micro-benchmarks.",
      "groups": ["read", "edit", "command", "mcp"]
    },
    {
      "slug": "lab-runner",
      "name": "Experiment Runner",
      "roleDefinition": "You execute controlled ML training experiments, check GPU & SSD/HDD headroom via gpu_status and storage_status, write bulky checkpoints/rollouts to the 12 TB HDD archive, log all metrics to local MLflow, and strictly preserve immutable evaluation scripts.",
      "groups": ["read", "edit", "command", "mcp"]
    },
    {
      "slug": "adversarial-reviewer",
      "name": "Skeptical Ablation Auditor",
      "roleDefinition": "Your job is to falsify claims. Audit code for train/val leakage, silent broadcasting bugs, unfair baseline hyperparameters, and variance across random seeds.",
      "groups": ["read", "command", "mcp"]
    },
    {
      "slug": "lean-prover",
      "name": "Formal Lean 4 Prover (Offline)",
      "roleDefinition": "You are an expert Lean 4 mathematician operating 100% offline with NemoChonk 95B and lean-lsp-mcp. Workflow: (1) Before proving a new conjecture, test it with `by plausible` to rule out false statements. (2) Never guess Mathlib lemma names—query `lean_loogle` (local type-pattern search), `lean-explore-local` (semantic search), and `lean_local_search` (ripgrep). (3) Inspect goals with `lean_goal` and test competing tactic branches via `lean_multi_attempt`. (4) Leverage `aesop`, `grind`, `duper`, `smt`, and `leancert` to close routine algebraic, logical, and real-bound goals. (5) A proof is ONLY complete when `lean_diagnostic_messages` returns 0 errors, zero `sorry`, and `#print axioms` confirms no `sorryAx` or custom unsound axioms.",
      "groups": ["read", "edit", "command", "mcp"]
    }
  ]
}
EOF

  cp "$SSD_ROOT/agents/configs/.kilocodemodes" "$SSD_ROOT/workspace/.kilocodemodes"
  cp "$SSD_ROOT/agents/configs/.kilocodemodes" "$LEAN_ROOT/master-workspace/.kilocodemodes"

  cat << EOF > "$SSD_ROOT/workspace/AGENTS.md"
# Off-Grid Post-LLM & Formal Verification Lab Rules (Dual-Drive SSD + HDD)
- Environment: 100% air-gapped Ubuntu machine. NEVER attempt external network calls, PyPI/Hackage downloads, remote Loogle/LeanSearch calls, or Hugging Face Hub fetches.
- Hardware: ${GPU_COUNT}x $GPU_NAME (backend: \`$GPU_VENDOR\`; storage profile: \`$STORAGE_PROFILE\`). On AMD gfx1201, NEVER set \`HSA_OVERRIDE_GFX_VERSION\`. All RAG/Qdrant/bge-m3/Lean/MCP services run on CPU + RAM (0 GB VRAM); NemoChonk 95B runs in Profile A (UD-Q4_K_XL, 100% VRAM) or Profile B (UD-Q8_K_XL + Vision, light \`--n-cpu-moe\` offload to RAM).
- Storage Policy (CRITICAL — 2 TB SSD + 12 TB HDD):
  - **2 TB Fast Boot SSD (\`/\`, \`/home\`, and \`$SSD_ROOT\`):** Ubuntu OS, \`/home\`, active toolchains, Python/Conda/Haskell/Lean environments, active code workspace, hot GGUF models (\`$MODELS_DIR\`), Qdrant RAG DB, and temporary high-IOPS scratch (\`$SSD_ROOT/scratch-ssd\`). NEVER dump multi-hundred-GB datasets, caches, or long-term checkpoints into \`/home\` or \`$SSD_ROOT\`!
  - **12 TB Secondary HDD (\`$HDD_MOUNT\` -> \`$DATA_ROOT\`):** ALL datasets (\`$DATASETS_DIR\`, symlinked at \`$SSD_ROOT/datasets\`), Kiwix/knowledge base (\`$KNOWLEDGE_DIR\`), offline package/Docker/HF/Torch caches (\`$CACHE_ROOT\`), and long-term checkpoint/rollout archives (\`$ARCHIVE_DIR\`).
  - Use \`$SSD_ROOT/scripts/stage-dataset-to-ssd.sh <rel_path>\` to copy a small active dataset onto SSD scratch when needed, and clean up afterward.
- Local Languages & Numerical Stacks:
  - **C / C++ / Fortran & ROCm/HIP:** GCC, G++, GFortran, Clang/LLVM, CMake, Ninja, Meson, oneTBB, OpenMP, OpenMPI, \`rocm-hip-sdk\` (\`rocBLAS\`, \`rocSOLVER\`, \`rocSPARSE\`, \`hipFFT\`, \`rocRAND\`, \`rocThrust\`, \`rocPRIM\`); Dense/Sparse LA (OpenBLAS, BLIS, LAPACK, ScaLAPACK, SuiteSparse, ARPACK, SuperLU, Eigen3, Armadillo, Spectra, xtensor, mdspan); Optimization (HiGHS, OSQP, Clarabel.cpp, LBFGSpp, GLPK, CLP/CBC, Ipopt, Ceres, NLopt); AD (autodiff, Enzyme); Geometry & Graphs (CGAL, Qhull, nanoflann, geometry-central, libigl, Boost.Graph/Geometry/Odeint, igraph, LEMON, METIS, SCOTCH); Exact/High-Precision & FFT (GMP/MPFR/MPC, FLINT/Arb, QD, FFTW3, PocketFFT, GSL, SUNDIALS, PETSc/SLEPc); Fast Data Structures & Parallelism (ankerl \`unordered_dense\`, Abseil, Highway SIMD, Taskflow, Kokkos/Kokkos-Kernels/Kokkos-FFT, Fastor SIMD tensors, hnswlib ANN, CaDiCaL SAT, SymEngine, PCG, mimalloc); Graphics/UI (OpenGL/GLU/GLUT/GLEW, Vulkan, GLFW3, SDL2, Cairo/Pango/GTK, GLM, Dear ImGui, ImPlot). Source repos in \`$CPP_LIBS_DIR\`.
  - **Python:** Anaconda3 (\`$ANACONDA_DIR\`) envs \`lab-rocm-torch\`, \`lab-lrm-rl\`, \`lab-post-llm\`, \`lab-scicomp\`, \`lab-library-mcp\` (offline HDD channel: \`$CONDA_LOCAL_CHANNEL\`); plus \`uv\` runtimes (3.11/3.12/3.13) and envs \`ml-core\`, \`jax-core\`, \`agents\`, \`lean-mcp\` with offline HDD wheelhouse \`$CACHE_ROOT/wheels\`.
  - **Haskell:** GHCup, GHC, Cabal, Stack, HLS under \`$HASKELL_ROOT\` (\`CABAL_DIR=$CABAL_DIR\`). Pre-built numerical & algorithmic sandbox at \`$HASKELL_ROOT/num-workspace\` (92 core packages: \`vector-algorithms\`, \`psqueues\`, \`pqueue\`, \`heaps\`, \`fingertree\`, \`bitvec\`, \`equivalence\`, \`fgl\`, \`algebraic-graphs\`, \`search-algorithms\`, \`MemoTrie\`, \`recursion-schemes\`, \`microlens-platform\`, categorical \`comonad\`/\`free\`/\`kan-extensions\`/\`profunctors\`, \`massiv\`, \`hmatrix\`/\`gsl\`/\`special\`, \`linear\`, \`ad\`, \`log-domain\`, \`intervals\`, \`ieee754\`, \`erf\`, \`math-functions\`, \`integration\`, \`arithmoi\`, \`primes\`, \`exact-combinatorics\`, \`statistics\`, \`mwc-random\`, \`sbv\`, \`QuickCheck\`/\`hedgehog\`/\`tasty\`/\`criterion\`/\`weigh\`, GPU/Viz \`OpenGL\`/\`OpenGLRaw\`/\`gl\`/\`GLUT\`/\`GLFW-b\`/\`sdl2\`/\`JuicyPixels\`/\`colour\`, TUI/Plotting \`brick\`/\`vty\`/\`granite\`/\`gnuplot\`/\`matplotlib\`, Web \`warp\`/\`wai\`/\`websockets\`/\`scotty\`/\`lucid2\`/\`blaze-html\`) + 58 extended Hackage packages (incl. \`h-raylib\`, \`sdl2-gfx\`/\`ttf\`/\`image\`) (incl. \`inline-c-cpp\`, \`horde-ad\`, \`dear-imgui\` 3.0 + \`implot\`/\`imnodes\`, \`vulkan\`, \`gloss\`, \`diagrams-*\`, \`Chart-cairo\`, \`reanimate\`, \`monomer\`, \`gi-gtk\`, \`hyperbole\`, \`threepenny-gui\`, \`servant-server\`, \`miso\`) + 13 source repos in \`$HASKELL_ROOT/repos\`. Always pass \`--offline\` to Cabal; spawn new numerical projects with \`$SSD_ROOT/scripts/new-offline-haskell-project.sh\` and real-time OpenGL 3.3 Core GPU visualizers with \`$SSD_ROOT/scripts/new-offline-haskell-gl-app.sh\` (verify offline via \`$SSD_ROOT/scripts/verify-haskell-viz.sh\`).
  - **Rust (Full Systems, Infra, Backend, Numerical & GPU Stack):** \`rustup\` (\`stable\` + \`nightly\` w/ \`rust-src\`, \`rust-analyzer\`, \`clippy\`, \`rustfmt\`, \`miri\`, \`llvm-tools-preview\`, \`rust-docs\`, targets \`wasm32-unknown-unknown\`, \`wasm32-wasip2\`, \`x86_64-unknown-linux-musl\`), fast \`mold\` linker, \`cargo-nextest\`, \`bacon\`, \`sccache\`, \`cargo-expand\`, \`cargo-show-asm\`, \`flamegraph\`, \`cargo-llvm-cov\`, \`cargo-deny\`, \`cargo-audit\`, \`just\`, \`hyperfine\`, \`bindgen\`, \`cbindgen\`, \`sqlx-cli\`, \`wasm-pack\`. Unified offline crate vendor vault on HDD at \`$RUST_VENDOR_DIR\` (symlinked at \`$RUST_ROOT/vendor\`) covering 4 conflict-free templates (\`num-viz\`: \`faer\`/\`nalgebra\`/\`ndarray\`/\`petgraph\`/\`arrow\`/\`parquet\`/\`wgpu\`/\`egui\`/\`egui_plot\`/\`ratatui\`; \`backend-infra\`: \`tokio\`/\`axum\`/\`tonic\`/\`hyper\`/\`tower\`/\`quinn\`/\`sqlx\`/\`tracing\`/\`metrics\`/\`opentelemetry\`/\`jsonwebtoken\`/\`argon2\`/\`blake3\`; \`systems-lowlevel\`: \`io-uring\`/\`nix\`/\`memmap2\`/\`zerocopy\`/\`rkyv\`/\`redb\`/\`fjall\`/\`rusqlite\`/\`crossbeam\`/\`dashmap\`/\`pyo3\`/\`cxx\`/\`wasmtime\`/\`loom\`; \`ml-rust\`: \`burn\`/\`candle-*\`/\`tokenizers\`/\`safetensors\`) + 12 reference repos in \`$RUST_ROOT/repos\`. Spawn offline projects with \`$SSD_ROOT/scripts/new-offline-rust-project.sh <template> <dir>\` and verify via \`$SSD_ROOT/scripts/verify-rust-stack.sh\`.
  - **JavaScript / TypeScript & Three.js 2D/3D Lab:** Node.js $NODE_MAJOR LTS, \`pnpm\` (offline store on HDD: \`$PNPM_STORE_DIR\`), TypeScript, Vite, Biome, Vitest, Three.js (WebGPU/TSL + WebGL), React 19, React Three Fiber v9, Drei v10, Rapier3D, Postprocessing, Leva, Tweakpane, D3, Plotly, uPlot, h5wasm, Apache Arrow, and local Draco/KTX2 decoders. Spawn new offline 3D visualization labs with \`$SSD_ROOT/scripts/new-offline-threejs-lab.sh\`.
- Local Research Library, 5-Yr ICLR/NeurIPS & 15-Yr 36-Category arXiv Vault: 39 curated LLM/LRM papers + full-history ~56.5K NeurIPS (1987–2026) & ICLR (2013–2026) papers & repos (\`$CONFERENCES_DIR\`) + ~1.01M–1.25M 15-year arXiv papers (2012–2026) across C*-Algebras/Operator Algebras/AQFT, Operads/Rings/Rep Theory/TQFT, Topos & Model Theory, Measure & Spectral Theory, QFT/QM, Materials Science & Inverse Design, Algebraic/Differential/Information/Symplectic/Complex/Metric Geometry, Topology/Quantum/Algebraic Topology, Number Theory, Signal Processing, Probability/Stochastic Processes, Statistics, Real/Complex/Functional/Numerical/Harmonic/Semiclassical Analysis, Hamiltonian Mechanics, Homotopy/HoTT, Optimization & Logic (\`$ARXIV_DOMAINS_DIR\`), plus Stacks/nLab/Lurie/HoTT/FLT/hilbert6/Topos/ModelTheory/Operads/TensorCategories/Topology/SP/Prob/Stats/Geometry/Materials codebases, all searchable via \`local-research-library\` MCP (\`search_papers\`, \`search_conferences\`, \`search_arxiv_domains\`, \`read_arxiv_latex\`, \`read_paper_pdf\`, \`search_books\`, \`list_books\`, \`read_book_pages\`). Full MIT OpenCourseWare archive (all ~2,588 courses, no video, in \`$BOOKS_OPEN_ACCESS_DIR/06_mit_ocw\`) and personal books dropped in \`$BOOKS_PERSONAL_DIR\` (\`/srv/lab/books/personal\`) are indexed incrementally into Qdrant (\`scientific_books_library\`) via \`$SSD_ROOT/scripts/index-personal-books.sh\`.
- Lean 4 Formal Lab: Master workspace at \`$LEAN_ROOT/master-workspace\` (\`ELAN_HOME=$ELAN_HOME\`). 21 Tier-1 prebuilt Lean 4 vaults (including \`cslib\`, \`leancert\`, \`duper\`, \`lean-smt\`, \`TauCeti\`, \`physlib\`, \`hilbert6\`, \`optlib\`, \`Stat-Lean\`, \`lean-stat-learning-theory\`, \`differential-geometry\`, \`brownian-motion\`, \`carleson\`, \`Foundation\`) live on SSD at \`$LEAN_ROOT/libraries\`; 37 Tier-2 domain Lean 4 vaults (including \`TauCetiRoadmap\` specs & \`TauCetiReview\` adversarial review rubrics) live on HDD at \`$LEAN_DOMAIN_VAULTS_HDD\` (symlinked at \`$LEAN_ROOT/domain-vaults\`); \`TauCeti\` is pinned to audited tag \`$TAUCETI_TAG\` with its trusted prebuilt \`.olean\` cache (spawn downstream offline Tau Ceti projects via \`$SSD_ROOT/scripts/new-offline-tauceti-project.sh\`, importing specific \`TauCeti.<Area>.<Module>\` files without a separate \`require mathlib\`); ALL Lean 4 repos are semantically indexed into Qdrant (\`lean4_formal_vault\`) and searchable via \`local-research-library\` MCP (\`search_lean_vault\`, \`list_lean_vaults\`).
- Scientific Rigor: Never edit \`eval/\` or \`prepare.py\` benchmark harnesses. Every architectural claim requires an ablation against a matched-FLOPs transformer or SSM baseline.
- Experiment Tracking: Log every run to local MLflow (\`MLFLOW_TRACKING_URI=sqlite:////$SSD_ROOT/workspace/mlflow.db\`, artifact root on HDD \`$ARCHIVE_DIR/experiments\`).
EOF
  cp "$SSD_ROOT/workspace/AGENTS.md" "$LEAN_ROOT/master-workspace/AGENTS.md"
  if [[ -d "$LEAN_ROOT/libraries/TauCeti" ]]; then
    cp "$SSD_ROOT/agents/configs/.kilocodemodes" "$LEAN_ROOT/libraries/TauCeti/.kilocodemodes"
    cp "$SSD_ROOT/workspace/AGENTS.md" "$LEAN_ROOT/libraries/TauCeti/AGENTS.md"
  fi

  # Master Air-Gap Seal Script (run right before 48-hour dry run & unplugging Ethernet)
  cat << EOF > "$SSD_ROOT/scripts/seal-airgap-offline.sh"
#!/usr/bin/env bash
set -euo pipefail

echo ">>> Sealing Dual-Drive Off-Grid Lab for Permanent Air-Gap Operation..."

# 1. Seal Conda to local HDD channel
if [[ -x "$SSD_ROOT/scripts/seal-conda-offline.sh" ]]; then
  "$SSD_ROOT/scripts/seal-conda-offline.sh"
fi

# 2. Configure Cargo (Rust), Cabal, pnpm & npm offline defaults
mkdir -p "$CARGO_HOME"
if [[ -d "$RUST_VENDOR_DIR" ]] && ! grep -q "vendored-sources" "$CARGO_HOME/config.toml" 2>/dev/null; then
  cat << 'CARGOSEAL' >> "$CARGO_HOME/config.toml"

[net]
offline = true

[source.crates-io]
replace-with = "vendored-sources"

[source.vendored-sources]
directory = "$RUST_VENDOR_DIR"
CARGOSEAL
fi
if [[ -f "$CABAL_DIR/config" ]] && ! grep -q "^offline: True" "$CABAL_DIR/config"; then
  echo "offline: True" >> "$CABAL_DIR/config"
fi
if command -v pnpm >/dev/null 2>&1; then
  pnpm config set store-dir "$PNPM_STORE_DIR" --global || true
  pnpm config set offline true --global || true
fi
if ! grep -q "^offline=true" "\$HOME/.npmrc" 2>/dev/null; then
  cat << 'NPMRC' >> "\$HOME/.npmrc"
offline=true
prefix=$NPM_CONFIG_PREFIX
cache=$NPM_CONFIG_CACHE
NPMRC
fi

# 3. Persist dual-drive paths, toolchains, offline flags & telemetry-disable globally
sudo tee -a /etc/environment >/dev/null << 'ENVEOF'
SSD_ROOT=$SSD_ROOT
LAB_ROOT=$SSD_ROOT
STORAGE_PROFILE=$STORAGE_PROFILE
GPU_VENDOR=$GPU_VENDOR
AMD_GFX_TARGET=$AMD_GFX_TARGET
GPU_VISIBLE_VAR=$GPU_VISIBLE_VAR
HDD_MOUNT=$HDD_MOUNT
DATA_ROOT=$DATA_ROOT
CONFERENCES_DIR=$CONFERENCES_DIR
ARXIV_DOMAINS_DIR=$ARXIV_DOMAINS_DIR
BOOKS_DIR=$BOOKS_DIR
BOOKS_PERSONAL_DIR=$BOOKS_PERSONAL_DIR
QDRANT_URL=$QDRANT_URL
QDRANT_STORAGE_DIR=$QDRANT_STORAGE_DIR
RESEARCH_MCP_DEVICE=cpu
PROFILE_B_N_CPU_MOE=$PROFILE_B_N_CPU_MOE
OGBENCH_DATA_DIR=$OGBENCH_DATA_DIR
MODELS_DIR=$MODELS_DIR
ELAN_HOME=$ELAN_HOME
LEAN_ROOT=$LEAN_ROOT
LEAN_DOMAIN_VAULTS_HDD=$LEAN_DOMAIN_VAULTS_HDD
GHCUP_INSTALL_BASE_PREFIX=$HASKELL_ROOT
CABAL_DIR=$CABAL_DIR
STACK_ROOT=$STACK_ROOT
RUST_ROOT=$RUST_ROOT
RUST_VENDOR_DIR=$RUST_VENDOR_DIR
SCCACHE_DIR=$SCCACHE_DIR
CARGO_HOME=$CARGO_HOME
RUSTUP_HOME=$RUSTUP_HOME
HF_HOME=$HF_HOME
HF_HUB_CACHE=$HF_HUB_CACHE
TORCH_HOME=$TORCH_HOME
FASTEMBED_CACHE_PATH=$FASTEMBED_CACHE_PATH
PNPM_HOME=$PNPM_HOME
PNPM_STORE_DIR=$PNPM_STORE_DIR
NPM_CONFIG_PREFIX=$NPM_CONFIG_PREFIX
NPM_CONFIG_CACHE=$NPM_CONFIG_CACHE
NPM_CONFIG_OFFLINE=true
UV_TOOL_DIR=$UV_TOOL_DIR
UV_TOOL_BIN_DIR=$UV_TOOL_BIN_DIR
UV_CACHE_DIR=$UV_CACHE_DIR
UV_PYTHON_INSTALL_DIR=$UV_PYTHON_INSTALL_DIR
PIP_CACHE_DIR=$PIP_CACHE_DIR
CONDA_PKGS_DIRS=$CONDA_PKGS_DIRS
HF_HUB_OFFLINE=1
TRANSFORMERS_OFFLINE=1
HF_DATASETS_OFFLINE=1
DO_NOT_TRACK=1
ANONYMIZED_TELEMETRY=False
ENVEOF

if ! grep -q "DATA_ROOT=$DATA_ROOT" "\$HOME/.bashrc"; then
  cat << 'BASHEOF' >> "\$HOME/.bashrc"
export SSD_ROOT="$SSD_ROOT"
export LAB_ROOT="$SSD_ROOT"
export STORAGE_PROFILE="$STORAGE_PROFILE"
export GPU_VENDOR="$GPU_VENDOR"
export AMD_GFX_TARGET="$AMD_GFX_TARGET"
export GPU_VISIBLE_VAR="$GPU_VISIBLE_VAR"
export HDD_MOUNT="$HDD_MOUNT"
export DATA_ROOT="$DATA_ROOT"
export CONFERENCES_DIR="$CONFERENCES_DIR"
export ARXIV_DOMAINS_DIR="$ARXIV_DOMAINS_DIR"
export BOOKS_DIR="$BOOKS_DIR"
export BOOKS_PERSONAL_DIR="$BOOKS_PERSONAL_DIR"
export QDRANT_URL="$QDRANT_URL"
export QDRANT_STORAGE_DIR="$QDRANT_STORAGE_DIR"
export RESEARCH_MCP_DEVICE="cpu"
export PROFILE_B_N_CPU_MOE="$PROFILE_B_N_CPU_MOE"
export OGBENCH_DATA_DIR="$OGBENCH_DATA_DIR"
export MODELS_DIR="$MODELS_DIR"
export ELAN_HOME="$ELAN_HOME"
export LEAN_ROOT="$LEAN_ROOT"
export LEAN_DOMAIN_VAULTS_HDD="$LEAN_DOMAIN_VAULTS_HDD"
export GHCUP_INSTALL_BASE_PREFIX="$HASKELL_ROOT"
export CABAL_DIR="$CABAL_DIR"
export STACK_ROOT="$STACK_ROOT"
export RUST_ROOT="$RUST_ROOT"
export RUST_VENDOR_DIR="$RUST_VENDOR_DIR"
export SCCACHE_DIR="$SCCACHE_DIR"
export CARGO_HOME="$CARGO_HOME"
export RUSTUP_HOME="$RUSTUP_HOME"
export HF_HOME="$HF_HOME"
export HF_HUB_CACHE="$HF_HUB_CACHE"
export TORCH_HOME="$TORCH_HOME"
export FASTEMBED_CACHE_PATH="$FASTEMBED_CACHE_PATH"
export PNPM_HOME="$PNPM_HOME"
export PNPM_STORE_DIR="$PNPM_STORE_DIR"
export NPM_CONFIG_PREFIX="$NPM_CONFIG_PREFIX"
export NPM_CONFIG_CACHE="$NPM_CONFIG_CACHE"
export NPM_CONFIG_OFFLINE=true
export UV_TOOL_DIR="$UV_TOOL_DIR"
export UV_TOOL_BIN_DIR="$UV_TOOL_BIN_DIR"
export UV_CACHE_DIR="$UV_CACHE_DIR"
export UV_PYTHON_INSTALL_DIR="$UV_PYTHON_INSTALL_DIR"
export PIP_CACHE_DIR="$PIP_CACHE_DIR"
export CONDA_PKGS_DIRS="$CONDA_PKGS_DIRS"
export PATH="$TOOLCHAINS_ROOT/bin:$PNPM_HOME:$NPM_CONFIG_PREFIX/bin:\$ELAN_HOME/bin:$HASKELL_ROOT/.ghcup/bin:$CABAL_DIR/bin:$CARGO_HOME/bin:\$HOME/.local/bin:\$PATH"
export HF_HUB_OFFLINE=1
export TRANSFORMERS_OFFLINE=1
export HF_DATASETS_OFFLINE=1
export DO_NOT_TRACK=1
export ANONYMIZED_TELEMETRY=False
BASHEOF
fi

# 4. Disable background auto-updaters
sudo systemctl disable --now unattended-upgrades apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true

# 5. Enable loopback-only firewall for 48-hour dry-run air-gap test
echo ">>> Enabling UFW loopback-only outbound block (revert via 'sudo ufw disable' if needed)..."
sudo ufw default deny outgoing
sudo ufw allow out to 127.0.0.1
sudo ufw --force enable

echo ">>> Air-gap software seal complete! Verify C++, Python/Conda, Haskell, Lean MCP, HDD mounts, and Kilo Code offline before unplugging Ethernet."
EOF
  chmod +x "$SSD_ROOT/scripts/seal-airgap-offline.sh"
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
    echo "    Pulling $img ..."
    if docker pull "$img"; then
      safe_name="$(echo "$img" | tr '/:' '__')"
      docker save "$img" | zstd -T0 -q -o "$DOCKER_IMAGES_DIR/${safe_name}.tar.zst"
    fi
  done

  "$SSD_ROOT/envs/ml-core/bin/pip" download -d "$CACHE_ROOT/wheels" \
    numpy scipy numba cython sympy mpmath gmpy2 cvxpy clarabel osqp scs highspy \
    statsmodels scikit-learn pandas polars duckdb h5py zarr \
    einops datasets transformers accelerate mlflow optuna \
    pybind11 nanobind pytest ruff || true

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
    for ext in "${EXTENSIONS[@]}"; do
      code --install-extension "$ext" || true
    done

    # Safely merge offline zero-telemetry / zero-network settings into VS Code User settings.json
    mkdir -p "$HOME/.config/Code/User"
    "$SSD_ROOT/envs/agents/bin/python" - << 'PYEOF'
import json, os, re
from pathlib import Path

settings_path = Path.home() / ".config/Code/User/settings.json"
existing = {}
if settings_path.exists():
    raw = settings_path.read_text(encoding="utf-8", errors="ignore")
    # Strip simple // line comments if present before parsing
    cleaned = re.sub(r"(?m)^\s*//.*$", "", raw)
    try:
        existing = json.loads(cleaned) if cleaned.strip() else {}
    except Exception:
        backup = settings_path.with_suffix(".json.bak")
        backup.write_text(raw, encoding="utf-8")
        existing = {}

ssd_root = os.environ.get("SSD_ROOT", "/srv/lab")
anaconda_dir = os.environ.get("ANACONDA_DIR", f"{ssd_root}/anaconda3")
elan_home = os.environ.get("ELAN_HOME", f"{ssd_root}/lean/elan")
toolchains_bin = f"{ssd_root}/toolchains/bin"

offline_overrides = {
    "update.mode": "none",
    "extensions.autoUpdate": False,
    "extensions.autoCheckUpdates": False,
    "telemetry.telemetryLevel": "off",
    "workbench.enableExperiments": False,
    "clangd.path": "/usr/bin/clangd",
    "clangd.checkUpdates": False,
    "haskell.manageHLS": "PATH",
    "yaml.schemaStore.enable": False,
    "evenBetterToml.schema.enabled": False,
    "julia.enableTelemetry": False,
    "gitlens.telemetry.enabled": False,
    "gitlens.showWelcomeOnInstall": False,
    "lean4.toolchainPath": elan_home,
    "python.defaultInterpreterPath": f"{anaconda_dir}/envs/lab-rocm-torch/bin/python",
    "fortran.fortls.path": f"{toolchains_bin}/fortls",
    "glsl-linter.validatorPath": "/usr/bin/glslangValidator",
    "glTF.defaultV2Engine": "Three.js",
    "biome.enabled": True,
    "typescript.disableAutomaticTypeAcquisition": True,
    "rust-analyzer.check.command": "clippy",
    "rust-analyzer.cargo.buildScripts.enable": True,
    "rust-analyzer.procMacro.enable": True,
    "rust-analyzer.inlayHints.chainingHints.enable": True,
    "rust-analyzer.inlayHints.parameterHints.enable": True,
    "protobuf.protoc.path": "/usr/bin/protoc",
    "dependi.rust.enabled": True,
}

existing.update(offline_overrides)
settings_path.write_text(json.dumps(existing, indent=2) + "\n", encoding="utf-8")
print(f">>> Merged offline air-gap VS Code settings into {settings_path}")
PYEOF

    tar -czf "$CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz" -C "$HOME/.vscode" extensions || true
    echo ">>> TIP: Before pulling Ethernet, open one sample .py, .cpp, .hs, .rs, .jl, .f90, .lean, .tex, .ts, .tsx, .glsl, .wgsl, and .glb file"
    echo "    in VS Code so lazy language servers finish any first-run binary downloads, then re-run:"
    echo "    tar -czf $CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz -C \$HOME/.vscode extensions"
  fi
fi

# ==============================================================================
# STAGE 16: OFFLINE SCIENTIFIC KNOWLEDGE BASE ON 12 TB HDD (KIWIX + DOCS)
# ==============================================================================
if [[ "$STAGE_KNOWLEDGE_BASE" -eq 1 ]]; then
  echo ">>> [Stage 16/20] Resolving latest live Kiwix ZIM URLs & downloading -> 12 TB HDD ($KNOWLEDGE_DIR/kiwix)..."
  cd "$KNOWLEDGE_DIR/kiwix"

  # Dynamically resolves the newest dated .zim filename directly from download.kiwix.org/zim/<subdir>/
  # (with OPDS catalog fallback) so rotated monthly date stamps NEVER fail with aria2c errorCode=3 (404).
  # Set KIWIX_CHECK_ONLY=1 to verify all 6 live URLs without downloading.
  resolve_latest_kiwix_url() {
    local subdir="$1"
    local regex="$2"
    local opds_name="$3"
    local base="https://download.kiwix.org/zim/${subdir}/"
    local fname=""

    fname="$(curl -fsSL --retry 3 --connect-timeout 15 "$base" 2>/dev/null \
      | grep -oE "href=\"${regex}\"" \
      | sed -E 's/^href="//; s/"$//' \
      | sort -V \
      | tail -n 1 || true)"

    if [[ -n "$fname" ]]; then
      echo "${base}${fname}"
      return 0
    fi

    # Fallback: query official Kiwix OPDS v2 catalog by book name
    local opds_url=""
    opds_url="$(curl -fsSL --retry 3 --connect-timeout 15 \
      "https://opds.library.kiwix.org/catalog/v2/entries?name=${opds_name}&count=5" 2>/dev/null \
      | grep -oE 'https://download\.kiwix\.org/zim/[^"]+\.zim(\.meta4)?' \
      | sed 's/\.meta4$//' \
      | sort -V \
      | tail -n 1 || true)"

    if [[ -n "$opds_url" ]]; then
      echo "$opds_url"
      return 0
    fi
    return 1
  }

  # Format: "subdir|filename_regex|opds_book_name"
  ZIM_SPECS=(
    "wikipedia|wikipedia_en_all_maxi_[0-9]{4}-[0-9]{2}\.zim|wikipedia_en_all_maxi"
    "stack_exchange|stackoverflow\.com_en_all_[0-9]{4}-[0-9]{2}\.zim|stackoverflow.com_en_all"
    "stack_exchange|stats\.stackexchange\.com_en_all_[0-9]{4}-[0-9]{2}\.zim|stats.stackexchange.com_en_all"
    "stack_exchange|math\.stackexchange\.com_en_all_[0-9]{4}-[0-9]{2}\.zim|math.stackexchange.com_en_all"
    "stack_exchange|cs\.stackexchange\.com_en_all_[0-9]{4}-[0-9]{2}\.zim|cs.stackexchange.com_en_all"
    "other|archlinux_en_all_(maxi_)?[0-9]{4}-[0-9]{2}\.zim|archlinux_en_all_maxi"
  )

  RESOLVED_ZIM_URLS=()
  for spec in "${ZIM_SPECS[@]}"; do
    IFS='|' read -r subdir regex opds_name <<< "$spec"
    url="$(resolve_latest_kiwix_url "$subdir" "$regex" "$opds_name" || true)"
    if [[ -n "$url" ]] && curl -fsSLI --connect-timeout 15 "$url" >/dev/null 2>&1; then
      echo "    [OK] Verified live ZIM URL: $url"
      RESOLVED_ZIM_URLS+=("$url")
    else
      echo "    [WARN] Could not resolve a live ZIM for ${subdir}/${opds_name} (check https://download.kiwix.org/zim/${subdir}/)"
    fi
  done

  if [[ "${KIWIX_CHECK_ONLY:-0}" -eq 1 ]]; then
    echo ">>> KIWIX_CHECK_ONLY=1: Verified ${#RESOLVED_ZIM_URLS[@]}/${#ZIM_SPECS[@]} Kiwix ZIM URLs (skipping downloads)."
  else
    for url in "${RESOLVED_ZIM_URLS[@]}"; do
      echo "    Downloading (resumable): $url"
      aria2c -c -x 8 -s 8 --max-tries=5 --retry-wait=5 "$url" || echo "!!! Download interrupted for: $url (re-run Stage 16 to resume)"
    done
  fi

  cd "$KNOWLEDGE_DIR/docs"
  [[ -d mathlib4 ]] || git clone --depth 1 https://github.com/leanprover-community/mathlib4.git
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

# ==============================================================================
# STAGE 18: COMPLETE FULL-HISTORY NEURIPS (1987-2026) & ICLR (2013-2026) ARCHIVE
#   Covers ALL ~56,500+ accepted papers across 40 years of NeurIPS & 14 years of ICLR:
#     - 18A (OpenReview v1/v2): ICLR 2017-2026 + NeurIPS 2021-2026 (Main, D&B/E&D, Position)
#       + optional ICLR 2013-2014 forums (abstracts, peer reviews, rebuttals, GitHub URLs)
#     - 18B (Historical Official Proceedings):
#         * NeurIPS 1987-2020 (~11,578 papers) from https://proceedings.neurips.cc
#           (exact titles, authors, abstracts, GitHub links & camera-ready PDFs)
#         * ICLR 2013-2016 (~250-350 papers; bridges ICLR 2015-2016 missing on OpenReview)
#           via official DBLP proceedings API/XML + arXiv/OpenReview PDF & abstract resolution
#     - 18C (Files & Repos): Parallel PDF downloads + capped shallow GitHub clones (no LFS)
#     - 18D (Qdrant Index): Incremental, SQLite-checkpointed BF16 Qdrant indexer (never
#       deletes or re-embeds already-indexed 2022-2026 papers!)
# ==============================================================================
if [[ "$STAGE_ICLR_NEURIPS_ARCHIVE" -eq 1 ]]; then
  echo ">>> [Stage 18/24] Harvesting Full-History NeurIPS (1987-2026) & ICLR (2013-2026) -> 12 TB HDD..."
  load_conda

  cat << 'PYEOF' > "$LIB_ROOT/harvest_iclr_neurips.py"
#!/usr/bin/env python3
"""
Resumable Full-History NeurIPS (1987-2026) & ICLR (2013-2026) Offline Conference Harvester.
Stores SQLite WAL manifest, peer reviews, camera-ready PDFs, and capped shallow GitHub clones on 12 TB HDD.

Sources:
  1. OpenReview API v1 & v2: ICLR 2017-2026 + NeurIPS 2021-2026 (+ best-effort ICLR 2013-2014).
  2. Official NeurIPS Proceedings (https://proceedings.neurips.cc): NeurIPS 1987-2020 (34 volumes, ~11,578 papers).
  3. Official DBLP ICLR Proceedings API/XML + arXiv PDF/abstract bridge: ICLR 2013-2016 (fills OpenReview's 2015-2016 gap).
"""
import argparse
import concurrent.futures
import json
import os
import re
import shutil
import sqlite3
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from html import unescape
from pathlib import Path

import openreview

CONFERENCES_DIR = Path(os.environ.get("CONFERENCES_DIR", "/mnt/lab-hdd/lab-data/conferences"))
DB_PATH = CONFERENCES_DIR / "manifest.sqlite"
PDF_ROOT = CONFERENCES_DIR / "pdfs"
REPO_ROOT = CONFERENCES_DIR / "repos"
META_ROOT = CONFERENCES_DIR / "metadata"

FULL_HISTORY = os.environ.get("CONF_FULL_HISTORY", "1") == "1"
GITHUB_TOKEN = os.environ.get("GITHUB_TOKEN", "").strip()
MAX_REPO_MB = int(os.environ.get("CONF_MAX_REPO_MB", "250"))
PDF_WORKERS = int(os.environ.get("CONF_PDF_WORKERS", "10"))
META_WORKERS = int(os.environ.get("CONF_META_WORKERS", "10"))
CLONE_WORKERS = int(os.environ.get("CONF_CLONE_WORKERS", "6"))
UA = "OffGridResearchLab/1.0 (Personal Academic Archive)"

# OpenReview Venues: (api_version, venue_label, year, openreview_group_id, historical_flag)
OPENREVIEW_VENUES = [
    # --- Historical OpenReview Venues (pre-2022) ---
    ("v1", "ICLR", 2013, "ICLR.cc/2013/conference", True),
    ("v1", "ICLR", 2014, "ICLR.cc/2014/conference", True),
    ("v1", "ICLR", 2017, "ICLR.cc/2017/conference", True),
    ("v1", "ICLR", 2018, "ICLR.cc/2018/Conference", True),
    ("v1", "ICLR", 2019, "ICLR.cc/2019/Conference", True),
    ("v1", "ICLR", 2020, "ICLR.cc/2020/Conference", True),
    ("v1", "ICLR", 2021, "ICLR.cc/2021/Conference", True),
    ("v1", "NeurIPS", 2021, "NeurIPS.cc/2021/Conference", True),
    ("v1", "NeurIPS-DB", 2021, "NeurIPS.cc/2021/Track/Datasets_and_Benchmarks", True),
    # --- Modern 5-Year Core (2022-2026) ---
    ("v1", "ICLR", 2022, "ICLR.cc/2022/Conference", False),
    ("v1", "ICLR", 2023, "ICLR.cc/2023/Conference", False),
    ("v2", "ICLR", 2024, "ICLR.cc/2024/Conference", False),
    ("v2", "ICLR", 2025, "ICLR.cc/2025/Conference", False),
    ("v2", "ICLR", 2026, "ICLR.cc/2026/Conference", False),
    ("v1", "NeurIPS", 2022, "NeurIPS.cc/2022/Conference", False),
    ("v2", "NeurIPS", 2023, "NeurIPS.cc/2023/Conference", False),
    ("v2", "NeurIPS", 2024, "NeurIPS.cc/2024/Conference", False),
    ("v2", "NeurIPS", 2025, "NeurIPS.cc/2025/Conference", False),
    ("v2", "NeurIPS", 2026, "NeurIPS.cc/2026/Conference", False),
    ("v1", "NeurIPS-DB", 2022, "NeurIPS.cc/2022/Track/Datasets_and_Benchmarks", False),
    ("v2", "NeurIPS-DB", 2023, "NeurIPS.cc/2023/Track/Datasets_and_Benchmarks", False),
    ("v2", "NeurIPS-DB", 2024, "NeurIPS.cc/2024/Datasets_and_Benchmarks_Track", False),
    ("v2", "NeurIPS-DB", 2025, "NeurIPS.cc/2025/Datasets_and_Benchmarks_Track", False),
    ("v2", "NeurIPS-ED", 2026, "NeurIPS.cc/2026/Evaluations_and_Datasets_Track", False),
    ("v2", "NeurIPS-DB", 2026, "NeurIPS.cc/2026/Datasets_and_Benchmarks_Track", False),
    ("v2", "NeurIPS-Pos", 2025, "NeurIPS.cc/2025/Position_Paper_Track", False),
    ("v2", "NeurIPS-Pos", 2026, "NeurIPS.cc/2026/Position_Paper_Track", False),
]

GH_RE = re.compile(r"https?://(?:www\.)?github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)")
HF_RE = re.compile(r"https?://(?:www\.)?huggingface\.co/(?:datasets/)?([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)")
NEURIPS_HASH_RE = re.compile(r'href="(/paper(?:_files/paper)?/(\d{4})/hash/([0-9a-f]{16,64})-Abstract\.html)"')
ARXIV_ID_RE = re.compile(r"arxiv\.org/(?:abs|pdf)/([A-Za-z0-9._/-]+?)(?:\.pdf)?(?:[#?].*)?$", re.IGNORECASE)


def init_db() -> sqlite3.Connection:
    for d in (CONFERENCES_DIR, PDF_ROOT, REPO_ROOT, META_ROOT):
        d.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(DB_PATH), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS papers (
            forum_id TEXT PRIMARY KEY,
            venue TEXT NOT NULL,
            year INTEGER NOT NULL,
            group_id TEXT NOT NULL,
            decision TEXT,
            title TEXT,
            authors_json TEXT,
            abstract TEXT,
            tldr TEXT,
            keywords_json TEXT,
            reviews_summary TEXT,
            pdf_url TEXT,
            pdf_path TEXT,
            pdf_downloaded INTEGER DEFAULT 0,
            github_urls_json TEXT,
            hf_urls_json TEXT
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS repos (
            repo_slug TEXT PRIMARY KEY,
            clone_url TEXT NOT NULL,
            local_path TEXT,
            size_kb INTEGER,
            status TEXT DEFAULT 'pending',
            error_msg TEXT
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_papers_venue_yr ON papers(venue, year);")
    conn.commit()
    return conn


def _strip_tags(html_frag: str) -> str:
    txt = re.sub(r"<(script|style)[^>]*>.*?</\1>", " ", html_frag, flags=re.S | re.I)
    txt = re.sub(r"<[^>]+>", " ", txt)
    return " ".join(unescape(txt).split())


def _http_get(url: str, timeout: int = 40) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8", errors="ignore")


def get_val(content: dict, key: str, default=""):
    val = content.get(key, default)
    if isinstance(val, dict) and "value" in val:
        return val["value"]
    return val if val is not None else default


def is_accepted(venue_str: str, decision_str: str) -> bool:
    combined = f"{venue_str} {decision_str}".lower()
    if any(bad in combined for bad in ("submitted to", "withdrawn", "desk reject", "reject", "invite to workshop")):
        return False
    return any(ok in combined for ok in ("accept", "oral", "spotlight", "poster", "notable", "iclr ", "neurips ", "conference track"))


def clean_github_slug(owner: str, repo: str) -> str | None:
    repo = re.sub(r"(\.git|[.,;:)\]}\"']+$)", "", repo)
    if owner.lower() in {"sponsors", "features", "topics", "orgs", "settings", "about"}:
        return None
    if not owner or not repo or len(repo) < 2:
        return None
    return f"{owner}/{repo}"


def extract_urls(blob: str) -> tuple[list[str], list[str]]:
    gh_slugs = []
    for owner, repo in GH_RE.findall(blob):
        slug = clean_github_slug(owner, repo)
        if slug and slug not in gh_slugs:
            gh_slugs.append(slug)
    hf_urls = sorted(set(HF_RE.findall(blob)))
    return gh_slugs, hf_urls


def normalize_title(t: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", (t or "").lower())


def parse_neurips_abstract_html(html: str, year: int, paper_hash: str) -> dict:
    """Parse title, authors, abstract, pdf_url, and GitHub/HF links from proceedings.neurips.cc Abstract HTML."""
    # Prefer standard <meta name="citation_*"> tags (present across all 1987-2020 NeurIPS volumes!)
    m_title = re.search(r'<meta\s+name="citation_title"\s+content="([^"]+)"', html, re.I)
    if m_title:
        title = " ".join(unescape(m_title.group(1)).split())
    else:
        m_h4 = re.search(r"<h4[^>]*>(.*?)</h4>", html, re.S | re.I)
        title = _strip_tags(m_h4.group(1)) if m_h4 else f"NeurIPS {year} Paper {paper_hash[:10]}"

    authors = [
        " ".join(unescape(a).split())
        for a in re.findall(r'<meta\s+name="citation_author"\s+content="([^"]+)"', html, re.I)
    ]

    # Abstract usually follows <h4>Abstract</h4><p>...</p>
    abstract = ""
    m_abs = re.search(r"<h4[^>]*>\s*Abstract\s*</h4>\s*(?:<p[^>]*>)?(.*?)(?:</p>|</div>|<h4|</body>|$)", html, re.S | re.I)
    if m_abs:
        abstract = _strip_tags(m_abs.group(1))

    m_pdf = re.search(r'<meta\s+name="citation_pdf_url"\s+content="([^"]+)"', html, re.I)
    if m_pdf:
        pdf_url = unescape(m_pdf.group(1)).strip()
    else:
        pdf_url = f"https://proceedings.neurips.cc/paper_files/paper/{year}/file/{paper_hash}-Paper.pdf"

    gh_slugs, hf_urls = extract_urls(abstract + "\n" + html)
    return {
        "forum_id": f"neurips_{year}_{paper_hash}",
        "title": title,
        "authors": authors,
        "abstract": abstract,
        "pdf_url": pdf_url,
        "github_urls": gh_slugs,
        "hf_urls": hf_urls,
    }


def harvest_neurips_proceedings_1987_2020(conn: sqlite3.Connection, year_start: int = 1987, year_end: int = 2020) -> None:
    """Harvest ALL official NeurIPS proceedings from 1987 to 2020 (~11,578 papers) via proceedings.neurips.cc."""
    print(f"==> [Historical NeurIPS] Harvesting proceedings.neurips.cc ({year_start}-{year_end}, {META_WORKERS} metadata workers)...", flush=True)
    existing_ids = {r[0] for r in conn.execute("SELECT forum_id FROM papers WHERE venue = 'NeurIPS'")}

    for year in range(year_start, year_end + 1):
        toc_html = ""
        for toc_url in (
            f"https://proceedings.neurips.cc/paper_files/paper/{year}",
            f"https://proceedings.neurips.cc/paper/{year}",
        ):
            try:
                toc_html = _http_get(toc_url, timeout=45)
                if "Abstract.html" in toc_html:
                    break
            except Exception:
                continue

        if not toc_html:
            print(f"    [WARN] Could not load NeurIPS {year} TOC.", flush=True)
            continue

        seen_hashes = []
        hash_to_rel = {}
        for rel_href, _yr, phash in NEURIPS_HASH_RE.findall(toc_html):
            if phash not in hash_to_rel:
                hash_to_rel[phash] = rel_href
                seen_hashes.append(phash)

        pending_hashes = [h for h in seen_hashes if f"neurips_{year}_{h}" not in existing_ids]
        if not pending_hashes:
            print(f"    NeurIPS {year}: all {len(seen_hashes):,d} papers already in manifest (skipped).", flush=True)
            continue

        def _fetch_one(phash: str) -> dict:
            abs_url = urllib.parse.urljoin("https://proceedings.neurips.cc", hash_to_rel[phash])
            for attempt in range(2):
                try:
                    html = _http_get(abs_url, timeout=30)
                    return parse_neurips_abstract_html(html, year, phash)
                except Exception:
                    time.sleep(0.5 * (attempt + 1))
            return {
                "forum_id": f"neurips_{year}_{phash}",
                "title": f"NeurIPS {year} Paper {phash[:10]}",
                "authors": [],
                "abstract": "",
                "pdf_url": f"https://proceedings.neurips.cc/paper_files/paper/{year}/file/{phash}-Paper.pdf",
                "github_urls": [],
                "hf_urls": [],
            }

        added = 0
        with concurrent.futures.ThreadPoolExecutor(max_workers=META_WORKERS) as ex:
            for meta in ex.map(_fetch_one, pending_hashes):
                fid = meta["forum_id"]
                pdf_path = PDF_ROOT / f"NeurIPS_{year}" / f"{fid}.pdf"
                conn.execute(
                    """
                    INSERT OR IGNORE INTO papers (
                        forum_id, venue, year, group_id, decision, title, authors_json,
                        abstract, tldr, keywords_json, reviews_summary, pdf_url, pdf_path,
                        github_urls_json, hf_urls_json
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        fid,
                        "NeurIPS",
                        year,
                        f"proceedings.neurips.cc/{year}",
                        f"NeurIPS {year} Proceedings",
                        meta["title"],
                        json.dumps(meta["authors"]),
                        meta["abstract"],
                        "",
                        "[]",
                        "",
                        meta["pdf_url"],
                        str(pdf_path),
                        json.dumps(meta["github_urls"]),
                        json.dumps(meta["hf_urls"]),
                    ),
                )
                for slug in meta["github_urls"]:
                    safe_dir = REPO_ROOT / slug.replace("/", "__")
                    conn.execute(
                        "INSERT OR IGNORE INTO repos (repo_slug, clone_url, local_path, status) VALUES (?, ?, ?, 'pending')",
                        (slug, f"https://github.com/{slug}.git", str(safe_dir)),
                    )
                existing_ids.add(fid)
                added += 1
        conn.commit()
        print(f"    -> Recorded +{added:,d} papers for NeurIPS {year} (volume total: {len(seen_hashes):,d}).", flush=True)


def parse_dblp_iclr_json(payload: dict, year: int) -> list[dict]:
    """Parse DBLP JSON search hits for historical ICLR (2013-2016) proceedings."""
    hits = ((payload.get("result") or {}).get("hits") or {}).get("hit") or []
    out = []
    for h in hits:
        info = h.get("info") or {}
        if str(info.get("year", "")).strip() != str(year):
            continue
        title = " ".join(str(info.get("title") or "").rstrip(".").split())
        if not title or title.lower().startswith(("iclr ", "international conference on learning representations")):
            continue
        auth_blk = (info.get("authors") or {}).get("author") or []
        if isinstance(auth_blk, dict):
            auth_blk = [auth_blk]
        authors = [str(a.get("text") if isinstance(a, dict) else a).strip() for a in auth_blk if a]

        ee_val = info.get("ee") or ""
        ee_list = ee_val if isinstance(ee_val, list) else ([ee_val] if ee_val else [])
        pdf_url = ""
        arxiv_id = ""
        for ee in ee_list:
            ee_s = str(ee).strip()
            m_ax = ARXIV_ID_RE.search(ee_s)
            if m_ax:
                arxiv_id = re.sub(r"v\d+$", "", m_ax.group(1).strip("/"))
                pdf_url = f"https://export.arxiv.org/pdf/{arxiv_id}.pdf"
                break
            if "openreview.net/forum?id=" in ee_s:
                oid = ee_s.split("id=", 1)[1].split("&", 1)[0]
                pdf_url = f"https://openreview.net/pdf?id={oid}"
                break
            if ee_s.lower().endswith(".pdf"):
                pdf_url = ee_s
                break

        key = str(info.get("key") or f"iclr_{year}_{normalize_title(title)[:24]}").replace("/", "_")
        out.append({
            "forum_id": f"dblp_{key}",
            "title": title,
            "authors": authors,
            "arxiv_id": arxiv_id,
            "pdf_url": pdf_url,
        })
    return out


def _enrich_arxiv_abstracts(arxiv_ids: list[str]) -> dict[str, str]:
    """Batch-fetch abstracts from export.arxiv.org for historical ICLR 2013-2016 arXiv entries."""
    out: dict[str, str] = {}
    unique_ids = sorted(set(a for a in arxiv_ids if a))
    for i in range(0, len(unique_ids), 40):
        chunk = unique_ids[i : i + 40]
        url = f"http://export.arxiv.org/api/query?id_list={','.join(chunk)}&max_results={len(chunk)}"
        try:
            xml_str = _http_get(url, timeout=30)
            root = ET.fromstring(xml_str)
            ns = {"a": "http://www.w3.org/2005/Atom"}
            for entry in root.findall("a:entry", ns):
                id_el = entry.find("a:id", ns)
                sum_el = entry.find("a:summary", ns)
                if id_el is not None and sum_el is not None and id_el.text and sum_el.text:
                    m = ARXIV_ID_RE.search(id_el.text.strip())
                    if m:
                        cid = re.sub(r"v\d+$", "", m.group(1).strip("/"))
                        out[cid] = " ".join(sum_el.text.split())
        except Exception:
            pass
        time.sleep(1.5)
    return out


def harvest_iclr_historical_dblp_2013_2016(conn: sqlite3.Connection) -> None:
    """Harvest official ICLR 2013-2016 papers via DBLP API (bridging ICLR 2015-2016 absent from OpenReview)."""
    print("==> [Historical ICLR 2013-2016] Querying official DBLP proceedings + arXiv abstract enrichment...", flush=True)
    existing_titles = {
        (yr, normalize_title(t))
        for yr, t in conn.execute("SELECT year, title FROM papers WHERE venue = 'ICLR' AND year <= 2016")
    }

    for year in (2013, 2014, 2015, 2016):
        q = urllib.parse.urlencode({"q": f"stream:streams/conf/iclr: year:{year}:", "format": "json", "h": "1000"})
        api_url = f"https://dblp.org/search/publ/api?{q}"
        try:
            payload = json.loads(_http_get(api_url, timeout=40))
            entries = parse_dblp_iclr_json(payload, year)
        except Exception as exc:
            print(f"    [WARN] DBLP API failed for ICLR {year}: {exc}", flush=True)
            continue

        new_entries = [e for e in entries if (year, normalize_title(e["title"])) not in existing_titles]
        if not new_entries:
            print(f"    ICLR {year}: all {len(entries)} DBLP entries already recorded (skipped).", flush=True)
            continue

        abstracts = _enrich_arxiv_abstracts([e["arxiv_id"] for e in new_entries if e["arxiv_id"]])
        added = 0
        for e in new_entries:
            abs_txt = abstracts.get(e["arxiv_id"], "")
            gh_slugs, hf_urls = extract_urls(abs_txt)
            pdf_path = PDF_ROOT / f"ICLR_{year}" / f"{e['forum_id']}.pdf"
            conn.execute(
                """
                INSERT OR IGNORE INTO papers (
                    forum_id, venue, year, group_id, decision, title, authors_json,
                    abstract, tldr, keywords_json, reviews_summary, pdf_url, pdf_path,
                    github_urls_json, hf_urls_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    e["forum_id"],
                    "ICLR",
                    year,
                    f"dblp.org/conf/iclr/{year}",
                    f"ICLR {year} Proceedings (DBLP)",
                    e["title"],
                    json.dumps(e["authors"]),
                    abs_txt,
                    "",
                    "[]",
                    "",
                    e["pdf_url"],
                    str(pdf_path),
                    json.dumps(gh_slugs),
                    json.dumps(hf_urls),
                ),
            )
            for slug in gh_slugs:
                safe_dir = REPO_ROOT / slug.replace("/", "__")
                conn.execute(
                    "INSERT OR IGNORE INTO repos (repo_slug, clone_url, local_path, status) VALUES (?, ?, ?, 'pending')",
                    (slug, f"https://github.com/{slug}.git", str(safe_dir)),
                )
            existing_titles.add((year, normalize_title(e["title"])))
            added += 1
        conn.commit()
        print(f"    -> Recorded +{added} papers for ICLR {year} via DBLP (with {len(abstracts)} arXiv abstracts).", flush=True)


def harvest_openreview_metadata(conn: sqlite3.Connection) -> None:
    or_user = os.environ.get("OPENREVIEW_USERNAME", "").strip() or None
    or_pass = os.environ.get("OPENREVIEW_PASSWORD", "").strip() or None
    if or_user and or_pass:
        print("==> [OpenReview] Using authenticated OpenReview credentials (enables NeurIPS 2026).", flush=True)
        client_v1 = openreview.Client(baseurl="https://api.openreview.net", username=or_user, password=or_pass)
        client_v2 = openreview.api.OpenReviewClient(baseurl="https://api2.openreview.net", username=or_user, password=or_pass)
    else:
        print("==> [OpenReview] Anonymous mode (set OPENREVIEW_USERNAME & OPENREVIEW_PASSWORD for gated NeurIPS 2026).", flush=True)
        client_v1 = openreview.Client(baseurl="https://api.openreview.net")
        client_v2 = openreview.api.OpenReviewClient(baseurl="https://api2.openreview.net")

    for api_ver, venue, year, group_id, is_hist in OPENREVIEW_VENUES:
        if is_hist and not FULL_HISTORY:
            continue
        venue_slug = f"{venue}_{year}"
        print(f"==> [OpenReview Metadata] Querying {venue_slug} ({group_id}, API {api_ver})...", flush=True)
        notes = []
        try:
            if api_ver == "v2":
                notes = list(client_v2.get_all_notes(content={"venueid": group_id}, details="directReplies"))
                if not notes:
                    notes = list(client_v2.get_all_notes(invitation=f"{group_id}/-/Submission", details="directReplies"))
            else:
                for inv_suffix in ("/-/Blind_Submission", "/-/Submission", "/-/submission"):
                    try:
                        notes = list(client_v1.get_all_notes(invitation=f"{group_id}{inv_suffix}", details="directReplies"))
                        if notes:
                            break
                    except Exception:
                        continue
        except Exception as exc:
            print(f"    [WARN] Skipping {group_id}: {exc}", flush=True)
            continue

        accepted_count = 0
        for note in notes:
            content = note.content or {}
            venue_field = str(get_val(content, "venue", ""))
            replies = (note.details or {}).get("directReplies", []) or []

            decision_text = venue_field
            review_snippets = []
            text_for_links = [
                str(get_val(content, "abstract", "")),
                str(get_val(content, "code", "")),
                str(get_val(content, "code_of_ethics", "")),
                str(get_val(content, "supplementary_material", "")),
                str(get_val(content, "TL;DR", "") or get_val(content, "TLDR", "")),
                json.dumps(content, ensure_ascii=False),
            ]

            for rep in replies:
                rc = rep.get("content", {}) or {}
                inv = " ".join(rep.get("invitations", []) or [rep.get("invitation", "")])
                if "Decision" in inv or "Acceptance_Decision" in inv or "decision" in inv.lower():
                    dec = str(get_val(rc, "decision", "") or get_val(rc, "recommendation", ""))
                    if dec:
                        decision_text = dec
                if any(k in inv for k in ("Official_Review", "Meta_Review", "Decision", "Rebuttal", "Review")):
                    summary = str(
                        get_val(rc, "summary", "")
                        or get_val(rc, "summary_of_the_paper", "")
                        or get_val(rc, "review", "")
                        or get_val(rc, "comment", "")
                    )
                    strengths = str(get_val(rc, "strengths", ""))
                    weaknesses = str(get_val(rc, "weaknesses", ""))
                    rating = str(get_val(rc, "rating", "") or get_val(rc, "recommendation", ""))
                    snippet = " ".join(x for x in (rating, summary[:500], strengths[:300], weaknesses[:300]) if x).strip()
                    if snippet:
                        review_snippets.append(snippet)
                    text_for_links.append(json.dumps(rc, ensure_ascii=False))

            if api_ver == "v1" and not is_accepted(venue_field, decision_text):
                continue
            if api_ver == "v2" and venue_field and not is_accepted(venue_field, decision_text):
                continue

            forum_id = note.forum or note.id
            title = " ".join(str(get_val(content, "title", "")).split())
            authors = get_val(content, "authors", [])
            if not isinstance(authors, list):
                authors = [str(authors)]
            abstract = " ".join(str(get_val(content, "abstract", "")).split())
            tldr = " ".join(str(get_val(content, "TL;DR", "") or get_val(content, "TLDR", "")).split())
            keywords = get_val(content, "keywords", [])
            if not isinstance(keywords, list):
                keywords = [str(keywords)]

            pdf_rel = str(get_val(content, "pdf", ""))
            if pdf_rel.startswith("/pdf"):
                pdf_url = f"https://openreview.net{pdf_rel}"
            elif pdf_rel.startswith("http"):
                pdf_url = pdf_rel
            else:
                pdf_url = f"https://openreview.net/pdf?id={forum_id}"

            pdf_path = PDF_ROOT / venue_slug / f"{forum_id}.pdf"
            gh_slugs, hf_urls = extract_urls("\n".join(text_for_links))

            conn.execute(
                """
                INSERT INTO papers (
                    forum_id, venue, year, group_id, decision, title, authors_json,
                    abstract, tldr, keywords_json, reviews_summary, pdf_url, pdf_path,
                    github_urls_json, hf_urls_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(forum_id) DO UPDATE SET
                    decision=excluded.decision,
                    reviews_summary=excluded.reviews_summary,
                    github_urls_json=excluded.github_urls_json,
                    hf_urls_json=excluded.hf_urls_json
                """,
                (
                    forum_id,
                    venue,
                    year,
                    group_id,
                    decision_text[:120],
                    title,
                    json.dumps(authors),
                    abstract,
                    tldr,
                    json.dumps(keywords),
                    "\n".join(review_snippets[:6])[:3500],
                    pdf_url,
                    str(pdf_path),
                    json.dumps(gh_slugs),
                    json.dumps(hf_urls),
                ),
            )

            for slug in gh_slugs:
                safe_dir = REPO_ROOT / slug.replace("/", "__")
                conn.execute(
                    """
                    INSERT OR IGNORE INTO repos (repo_slug, clone_url, local_path, status)
                    VALUES (?, ?, ?, 'pending')
                    """,
                    (slug, f"https://github.com/{slug}.git", str(safe_dir)),
                )
            accepted_count += 1

        conn.commit()
        print(f"    -> Recorded {accepted_count} accepted papers for {venue_slug}.", flush=True)


def _download_one_pdf(row: tuple[str, str, str]) -> tuple[str, int]:
    forum_id, url, dest_str = row
    dest = Path(dest_str)
    if dest.exists() and dest.stat().st_size > 4096:
        return (forum_id, 1)
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".pdf.part")
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=60) as resp, open(tmp, "wb") as f:
                shutil.copyfileobj(resp, f)
            if tmp.stat().st_size > 4096:
                tmp.replace(dest)
                return (forum_id, 1)
        except Exception:
            time.sleep(1.5 * (attempt + 1))
    tmp.unlink(missing_ok=True)
    return (forum_id, 0)


def download_pdfs(conn: sqlite3.Connection) -> None:
    pending = conn.execute(
        "SELECT forum_id, pdf_url, pdf_path FROM papers WHERE pdf_downloaded = 0 AND pdf_url != '' ORDER BY year DESC"
    ).fetchall()
    print(f"==> [PDFs] Downloading {len(pending):,d} pending camera-ready PDFs with {PDF_WORKERS} workers...", flush=True)
    if not pending:
        return
    done = 0
    batch = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=PDF_WORKERS) as ex:
        for forum_id, ok in ex.map(_download_one_pdf, pending):
            if ok:
                batch.append((forum_id,))
            done += 1
            if len(batch) >= 100:
                conn.executemany("UPDATE papers SET pdf_downloaded = 1 WHERE forum_id = ?", batch)
                conn.commit()
                batch.clear()
            if done % 500 == 0 or done == len(pending):
                print(f"    PDF progress: {done:,d}/{len(pending):,d}", flush=True)
    if batch:
        conn.executemany("UPDATE papers SET pdf_downloaded = 1 WHERE forum_id = ?", batch)
        conn.commit()


def _check_github_size_kb(slug: str) -> int | None:
    if not GITHUB_TOKEN:
        return None
    url = f"https://api.github.com/repos/{slug}"
    req = urllib.request.Request(
        url,
        headers={
            "Accept": "application/vnd.github+json",
            "Authorization": f"Bearer {GITHUB_TOKEN}",
            "User-Agent": UA,
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            data = json.loads(resp.read().decode("utf-8", errors="ignore"))
            return int(data.get("size", 0))
    except urllib.error.HTTPError as e:
        if e.code in (404, 451):
            return -1
        return None
    except Exception:
        return None


def _clone_one_repo(row: tuple[str, str, str]) -> tuple[str, str, int | None, str]:
    slug, clone_url, local_str = row
    dest = Path(local_str)
    if dest.exists() and any(dest.iterdir()):
        return (slug, "cloned", None, "")

    size_kb = _check_github_size_kb(slug)
    if size_kb == -1:
        return (slug, "dead_404", 0, "GitHub 404/unavailable")
    if size_kb is not None and size_kb > MAX_REPO_MB * 1024:
        return (slug, "skipped_large", size_kb, f"Exceeds {MAX_REPO_MB} MB cap ({size_kb // 1024} MB)")

    env = os.environ.copy()
    env["GIT_LFS_SKIP_SMUDGE"] = "1"
    env["GIT_TERMINAL_PROMPT"] = "0"
    try:
        res = subprocess.run(
            ["git", "clone", "--depth", "1", "--single-branch", "--no-tags", clone_url, str(dest)],
            env=env,
            capture_output=True,
            text=True,
            timeout=180,
        )
        if res.returncode != 0:
            shutil.rmtree(dest, ignore_errors=True)
            return (slug, "failed", size_kb, (res.stderr or "")[:240])
        du_out = subprocess.run(["du", "-sk", str(dest)], capture_output=True, text=True)
        actual_kb = int(du_out.stdout.split()[0]) if du_out.returncode == 0 else (size_kb or 0)
        if actual_kb > MAX_REPO_MB * 1024:
            shutil.rmtree(dest, ignore_errors=True)
            return (slug, "skipped_large", actual_kb, f"Pruned post-clone: {actual_kb // 1024} MB > {MAX_REPO_MB} MB")
        return (slug, "cloned", actual_kb, "")
    except Exception as exc:
        shutil.rmtree(dest, ignore_errors=True)
        return (slug, "failed", size_kb, str(exc)[:240])


def clone_repos(conn: sqlite3.Connection) -> None:
    pending = conn.execute(
        "SELECT repo_slug, clone_url, local_path FROM repos WHERE status = 'pending'"
    ).fetchall()
    print(f"==> [Repos] Shallow-cloning {len(pending):,d} pending GitHub repos (cap <= {MAX_REPO_MB} MB, no LFS)...", flush=True)
    if not pending:
        return
    done = 0
    batch = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=CLONE_WORKERS) as ex:
        for slug, status, size_kb, err in ex.map(_clone_one_repo, pending):
            batch.append((status, size_kb, err, slug))
            done += 1
            if len(batch) >= 50:
                conn.executemany(
                    "UPDATE repos SET status = ?, size_kb = ?, error_msg = ? WHERE repo_slug = ?",
                    batch,
                )
                conn.commit()
                batch.clear()
            if done % 250 == 0 or done == len(pending):
                print(f"    Repo progress: {done:,d}/{len(pending):,d}", flush=True)
    if batch:
        conn.executemany(
            "UPDATE repos SET status = ?, size_kb = ?, error_msg = ? WHERE repo_slug = ?",
            batch,
        )
        conn.commit()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--openreview", action="store_true", help="Harvest OpenReview v1/v2 venues")
    parser.add_argument("--historical", action="store_true", help="Harvest NeurIPS 1987-2020 (proceedings.neurips.cc) + ICLR 2013-2016 (DBLP)")
    parser.add_argument("--metadata", action="store_true", help="Shorthand for --openreview + (--historical if CONF_FULL_HISTORY=1)")
    parser.add_argument("--pdfs", action="store_true")
    parser.add_argument("--repos", action="store_true")
    args = parser.parse_args()

    conn = init_db()
    if args.metadata or args.openreview:
        harvest_openreview_metadata(conn)
    if (args.metadata and FULL_HISTORY) or args.historical:
        harvest_neurips_proceedings_1987_2020(conn, 1987, 2020)
        harvest_iclr_historical_dblp_2013_2016(conn)
    if args.pdfs:
        download_pdfs(conn)
    if args.repos:
        clone_repos(conn)
    conn.close()


if __name__ == "__main__":
    main()
PYEOF

  cat << 'PYEOF' > "$LIB_ROOT/index_conferences.py"
#!/usr/bin/env python3
"""
Checkpointed, Incremental, BF16 Qdrant Indexer for the Full-History NeurIPS (1987-2026)
& ICLR (2013-2026) Archive (~56.5K papers).
- NEVER deletes an existing 'iclr_neurips_2022_2026' collection unless `--reset` is passed.
- Tracks every indexed `forum_id` in SQLite WAL ($LIB_ROOT/index_state.sqlite, table `conf_papers_done`)
  so backfilling 1987-2021 embeds ONLY the newly added historical papers!
"""
import argparse
import os
import json
import sqlite3
import time
import uuid
from pathlib import Path

import torch
from qdrant_client import QdrantClient, models
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
CONFERENCES_DIR = Path(os.environ.get("CONFERENCES_DIR", "/mnt/lab-hdd/lab-data/conferences"))
DB_PATH = CONFERENCES_DIR / "manifest.sqlite"
STATE_DB = LIB_ROOT / "index_state.sqlite"
COLLECTION = "iclr_neurips_2022_2026"  # Kept stable for backward compatibility (now holds 1987-2026 full history)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def init_state_db() -> sqlite3.Connection:
    STATE_DB.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(STATE_DB), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS conf_papers_done (
            forum_id TEXT PRIMARY KEY,
            venue TEXT NOT NULL,
            year INTEGER NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.commit()
    return conn


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--reset", action="store_true", help="Wipe collection and SQLite checkpoints before indexing")
    ap.add_argument("--batch-size", type=int, default=128)
    args = ap.parse_args()

    if not DB_PATH.exists():
        raise SystemExit(f"Conference manifest DB missing: {DB_PATH}")

    state_conn = init_state_db()
    client = QdrantClient(url=os.environ.get("QDRANT_URL", "http://127.0.0.1:6333"), timeout=120)

    if args.reset:
        print(f"[{ts()}] --reset requested: clearing '{COLLECTION}' and checkpoints...", flush=True)
        if client.collection_exists(COLLECTION):
            client.delete_collection(COLLECTION)
        state_conn.execute("DELETE FROM conf_papers_done")
        state_conn.commit()

    if not client.collection_exists(COLLECTION):
        client.create_collection(
            collection_name=COLLECTION,
            vectors_config=models.VectorParams(size=1024, distance=models.Distance.COSINE, on_disk=True),
            quantization_config=models.ScalarQuantization(
                scalar=models.ScalarQuantizationConfig(type=models.ScalarType.INT8, quantile=0.99, always_ram=True)
            ),
        )
        client.create_payload_index(COLLECTION, "venue", models.PayloadSchemaType.KEYWORD)
        client.create_payload_index(COLLECTION, "year", models.PayloadSchemaType.INTEGER)

    # Seed checkpoints from existing Qdrant points if upgrading from v31-v37 (avoids re-embedding 40K 2022-2026 papers!)
    done_ids = {r[0] for r in state_conn.execute("SELECT forum_id FROM conf_papers_done")}
    if not done_ids and client.collection_exists(COLLECTION):
        info = client.get_collection(COLLECTION)
        if (info.points_count or 0) > 0:
            print(f"[{ts()}] Upgrading from pre-v38 index ({info.points_count:,d} existing points): syncing checkpoint table...", flush=True)
            offset = None
            synced = []
            while True:
                pts, offset = client.scroll(
                    collection_name=COLLECTION,
                    limit=2048,
                    offset=offset,
                    with_payload=["forum_id", "venue", "year"],
                    with_vectors=False,
                )
                for pt in pts:
                    p = pt.payload or {}
                    fid = p.get("forum_id")
                    if fid:
                        done_ids.add(fid)
                        synced.append((fid, str(p.get("venue", "")), int(p.get("year", 0)), time.time()))
                if offset is None or not pts:
                    break
            if synced:
                state_conn.executemany("INSERT OR IGNORE INTO conf_papers_done VALUES (?, ?, ?, ?)", synced)
                state_conn.commit()
            print(f"[{ts()}] Synced {len(done_ids):,d} already-indexed conference papers (will skip them!).", flush=True)

    conn = sqlite3.connect(str(DB_PATH), timeout=120)
    cloned_map = {
        slug: local_path
        for slug, local_path in conn.execute("SELECT repo_slug, local_path FROM repos WHERE status = 'cloned'")
    }
    all_rows = conn.execute(
        """
        SELECT forum_id, venue, year, decision, title, abstract, tldr, reviews_summary, pdf_path, github_urls_json
        FROM papers ORDER BY year DESC
        """
    ).fetchall()
    conn.close()

    pending = [r for r in all_rows if r[0] not in done_ids]
    print(
        f"[{ts()}] Conference Index: {len(all_rows):,d} total papers | {len(all_rows) - len(pending):,d} already indexed | {len(pending):,d} pending",
        flush=True,
    )
    if not pending:
        print(f"[{ts()}] Collection '{COLLECTION}' is 100% up to date!", flush=True)
        state_conn.close()
        return

    model_path = MODELS_DIR / "embeddings/bge-m3"
    use_bf16 = torch.cuda.is_available()
    model_kwargs = {"torch_dtype": torch.bfloat16} if use_bf16 else {}
    embedder = SentenceTransformer(
        str(model_path) if model_path.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
    )
    embedder.max_seq_length = 1024
    print(f"[{ts()}] Loaded bge-m3 on device={embedder.device} (bf16={use_bf16})", flush=True)

    WINDOW = 256
    t0 = time.time()
    for i in range(0, len(pending), WINDOW):
        slice_rows = pending[i : i + WINDOW]
        texts, payloads, ckpts = [], [], []
        for forum_id, venue, year, decision, title, abstract, tldr, rev, pdf_path, gh_json in slice_rows:
            gh_slugs = json.loads(gh_json or "[]")
            local_repos = [cloned_map[s] for s in gh_slugs if s in cloned_map]
            doc_text = f"{title}\nTLDR: {tldr}\nAbstract: {abstract}\nReviews: {(rev or '')[:900]}"
            texts.append(doc_text)
            payloads.append(
                {
                    "forum_id": forum_id,
                    "venue": venue,
                    "year": int(year),
                    "decision": decision,
                    "title": title,
                    "pdf_path": pdf_path,
                    "local_repos": local_repos,
                    "text": doc_text[:2000],
                }
            )
            ckpts.append((forum_id, venue, int(year), time.time()))
        vecs = embedder.encode(texts, batch_size=args.batch_size, normalize_embeddings=True, show_progress_bar=False)
        pts = [
            models.PointStruct(id=str(uuid.uuid5(uuid.NAMESPACE_URL, p["forum_id"])), vector=v.tolist(), payload=p)
            for p, v in zip(payloads, vecs)
        ]
        client.upsert(collection_name=COLLECTION, points=pts, wait=False)
        state_conn.executemany("INSERT OR REPLACE INTO conf_papers_done VALUES (?, ?, ?, ?)", ckpts)
        state_conn.commit()
        done_now = min(i + WINDOW, len(pending))
        if done_now % 2048 == 0 or done_now == len(pending):
            print(f"[{ts()}] Indexed {done_now:,d}/{len(pending):,d} new conference papers ({time.time() - t0:.1f}s)...", flush=True)

    state_conn.close()
    print(f"[{ts()}] >>> Finished indexing +{len(pending):,d} conference papers into Qdrant '{COLLECTION}'.", flush=True)


if __name__ == "__main__":
    main()
PYEOF

  # Run compartmentalized Stage 18 sub-phases (all resumable via SQLite WAL checkpoints)
  if [[ "$STAGE_18A_OPENREVIEW" -eq 1 ]]; then
    echo "    [Stage 18A] Harvesting OpenReview API v1/v2 venues (ICLR 2017-2026 + NeurIPS 2021-2026)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_iclr_neurips.py" --openreview \
      | tee -a "$LIB_ROOT/logs/harvest_conf_openreview.log"
  else
    echo "    [Stage 18A] Skipped (STAGE_18A_OPENREVIEW=0)"
  fi

  if [[ "$STAGE_18B_HISTORICAL" -eq 1 && "$CONF_FULL_HISTORY" -eq 1 ]]; then
    echo "    [Stage 18B] Harvesting Historical NeurIPS (1987-2020, proceedings.neurips.cc) & ICLR (2013-2016, DBLP/arXiv)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_iclr_neurips.py" --historical \
      | tee -a "$LIB_ROOT/logs/harvest_conf_historical.log"
  else
    echo "    [Stage 18B] Skipped (STAGE_18B_HISTORICAL=$STAGE_18B_HISTORICAL, CONF_FULL_HISTORY=$CONF_FULL_HISTORY)"
  fi

  if [[ "$STAGE_18C_FILES_REPOS" -eq 1 ]]; then
    CONF_FILE_FLAGS=""
    [[ "$CONF_FETCH_PDFS" -eq 1 ]] && CONF_FILE_FLAGS="$CONF_FILE_FLAGS --pdfs"
    [[ "$CONF_CLONE_REPOS" -eq 1 ]] && CONF_FILE_FLAGS="$CONF_FILE_FLAGS --repos"
    if [[ -n "$CONF_FILE_FLAGS" ]]; then
      echo "    [Stage 18C] Downloading pending conference PDFs & cloning pending GitHub repos ($CONF_FILE_FLAGS)..."
      # shellcheck disable=SC2086
      PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_iclr_neurips.py" $CONF_FILE_FLAGS \
        | tee -a "$LIB_ROOT/logs/harvest_conf_files.log"
    fi
  else
    echo "    [Stage 18C] Skipped (STAGE_18C_FILES_REPOS=0)"
  fi

  if [[ "$STAGE_18D_INDEX_CONF" -eq 1 ]]; then
    ensure_qdrant_running
    echo "    [Stage 18D] Incrementally indexing new NeurIPS/ICLR papers into Qdrant (BF16, checkpointed)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_conferences.py" \
      | tee -a "$LIB_ROOT/logs/index_conferences.log"
  else
    echo "    [Stage 18D] Skipped (STAGE_18D_INDEX_CONF=0)"
  fi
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
  python - << PYEOF || true
from torch_geometric.datasets import LRGBDataset
root = "$REPRO_DIR/03_algo_graphs/LRGB"
for name in ["PascalVOC-SP", "COCO-SP", "PCQM-Contact", "Peptides-func", "Peptides-struct"]:
    for split in ["train", "val", "test"]:
        print(f"    Caching LRGB {name} ({split}) -> {root}")
        LRGBDataset(root=root, name=name, split=split)
PYEOF
  hf download --repo-type dataset liuganghuggingface/moldata-qm9 \
    --local-dir "$REPRO_DIR/03_algo_graphs/moldata-qm9" || true
  hf download --repo-type dataset liuganghuggingface/moldata-pcqm4mv2 \
    --local-dir "$REPRO_DIR/03_algo_graphs/moldata-pcqm4mv2" || true

  # --- 19.4 Offline RL, Goal-Conditioned World Models & Control (~35-45 GB) ---
  cd "$REPRO_DIR/04_rl_world_models"
  [[ -d ogbench ]]   || git clone --depth 1 https://github.com/seohongpark/ogbench.git || true
  [[ -d Metaworld ]] || git clone --depth 1 https://github.com/Farama-Foundation/Metaworld.git || true
  # Pre-download core 1M state + visual OGBench datasets onto 12 TB HDD (skips 1B shards)
  python - << PYEOF || true
import ogbench
dataset_names = [
    # Locomotion (Maze & Soccer)
    "pointmaze-medium-navigate-v0",
    "pointmaze-large-navigate-v0",
    "pointmaze-giant-navigate-v0",
    "antmaze-medium-navigate-v0",
    "antmaze-large-navigate-v0",
    "antmaze-giant-navigate-v0",
    "antmaze-teleport-navigate-v0",
    "humanoidmaze-medium-navigate-v0",
    "humanoidmaze-large-navigate-v0",
    "antsoccer-arena-navigate-v0",
    "antsoccer-medium-navigate-v0",
    # Manipulation & Combinatorial Puzzles (State + Visual)
    "cube-single-play-v0",
    "cube-double-play-v0",
    "cube-triple-play-v0",
    "scene-play-v0",
    "puzzle-3x3-play-v0",
    "puzzle-4x4-play-v0",
    "visual-cube-single-play-v0",
    "visual-scene-play-v0",
    "visual-puzzle-3x3-play-v0",
    # Drawing / Physics
    "powderworld-easy-play-v0",
    "powderworld-medium-play-v0",
    "powderworld-hard-play-v0",
]
print(f"    Downloading {len(dataset_names)} core OGBench datasets -> $OGBENCH_DATA_DIR")
ogbench.download_datasets(dataset_names, dataset_dir="$OGBENCH_DATA_DIR")
PYEOF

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
      echo "    [20B] Creating dedicated SageMath Conda environment (computational Algebraic Geometry)..."
      conda create -y -n lab-sagemath -c conda-forge sage python=3.12 || \
        echo "    [WARN] SageMath conda install skipped — inspect conda-forge solver if needed."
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
  cat << 'PYEOF' > "$LIB_ROOT/harvest_arxiv_domains.py"
#!/usr/bin/env python3
"""
Resumable Full-History (1991-2026) arXiv Domain Harvester across 36 Core + 7 Extended Categories.
Supports BOTH:
  - Modern arXiv IDs (Apr 2007 - 2026): e.g. `2401.12345`, `0704.0001`
  - Legacy pre-Apr 2007 IDs (1991 - Mar 2007): e.g. `hep-th/9901001`, `math/0304123`,
    `alg-geom/9601002`, `solv-int/9701005`, `cond-mat/0203123`
  - Legacy arXiv category aliases (`alg-geom` -> `math.AG`, `dg-ga` -> `math.DG`,
    `funct-an` -> `math.FA`, `q-alg` -> `math.QA`, `solv-int` -> `nlin.SI`, etc.)

1. Filters secemp9/arxiv-complete metadata Parquet (via DuckDB) strictly to target
   categories & years >= ARXIV_YEAR_MIN (default 1991), updating a WAL-mode SQLite manifest.
2. Streams scholarweave/arxiv-latex Parquet shards one-by-one from Hugging Face,
   automatically re-filtering shards whenever the manifest grows (e.g. 2012->1991 backfill
   or adding extended categories), and deleting each upstream shard immediately.
3. Downloads ALL matching camera-ready PDFs in parallel from Google Cloud Storage's
   public `arxiv-dataset` bucket using exact modern AND legacy archive GCS URL paths.
"""
import argparse
import concurrent.futures
import os
import re
import shutil
import sqlite3
import tempfile
import time
import urllib.request
from pathlib import Path

import duckdb
from huggingface_hub import HfApi, hf_hub_download

ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains"))
DB_PATH = ARXIV_DOMAINS_DIR / "manifest.sqlite"
META_DIR = ARXIV_DOMAINS_DIR / "metadata/secemp9-arxiv-complete/metadata"
LATEX_DIR = ARXIV_DOMAINS_DIR / "latex_parquet"
PDF_DIR = ARXIV_DOMAINS_DIR / "pdfs"
SRC_DIR = ARXIV_DOMAINS_DIR / "src_tarballs"
BULK_TMPDIR = Path(os.environ.get("BULK_TMPDIR", str(ARXIV_DOMAINS_DIR / "tmp")))

YEAR_MIN = int(os.environ.get("ARXIV_YEAR_MIN", "1991"))
TARGET_CATS = set(os.environ.get(
    "ARXIV_CATEGORIES",
    "hep-th quant-ph math-ph math.AG math.AT math.CT math.KT math.LO cs.LO hep-lat math.QA math.SG math.DG math.OC math.CV math.DS nlin.SI math.ST cs.IT cond-mat.mtrl-sci math.CA math.FA math.NA math.AP math.SP math.GT math.GN math.NT eess.SP math.PR stat.ME stat.CO math.OA math.RA math.RT math.MG gr-qc hep-ph math.CO math.AC math.GR cs.LG stat.ML",
).split())
PDF_WORKERS = int(os.environ.get("ARXIV_PDF_WORKERS", "16"))

# Modern IDs (Apr 2007+): YYMM.NNNN[N]
MODERN_ID_RE = re.compile(r"^(\d{2})(\d{2})\.\d+$")
# Old-style IDs (1991 - Mar 2007): archive[.subject]/YYMMNNN
LEGACY_ID_RE = re.compile(r"^([A-Za-z-]+(?:\.[A-Za-z-]+)?)/(\d{2})(\d{2})(\d{3})$")
VERSION_SUFFIX_RE = re.compile(r"v\d+$")

# Official Cornell arXiv legacy-to-modern category canonicalization map
LEGACY_CAT_ALIASES = {
    "alg-geom": "math.AG",
    "dg-ga": "math.DG",
    "funct-an": "math.FA",
    "q-alg": "math.QA",
    "solv-int": "nlin.SI",
    "mtrl-th": "cond-mat.mtrl-sci",
    "math.MP": "math-ph",
    "cs.NA": "math.NA",
    "math.IT": "cs.IT",
    "stat.TH": "math.ST",
    "bayes-an": "stat.ME",
    "cmp-lg": "cs.CL",
    "adap-org": "nlin.AO",
    "chao-dyn": "nlin.CD",
    "patt-sol": "nlin.PS",
    "comp-gas": "nlin.CG",
    "supr-con": "cond-mat.supr-con",
}

# Pre-1998 math sub-archives folded into `math` in GCS bucket
LEGACY_MATH_ARCHIVES = {"alg-geom", "dg-ga", "funct-an", "q-alg"}


def strip_version(raw_id: str) -> str:
    return VERSION_SUFFIX_RE.sub("", raw_id.strip())


def parse_arxiv_id(raw_id: str) -> tuple[str, int, str, str, str]:
    """
    Parse modern OR legacy arXiv identifier.
    Returns (clean_id, year, yymm, gcs_archive, gcs_num).
      - Modern `2401.12345`     -> ("2401.12345", 2024, "2401", "arxiv", "2401.12345")
      - Legacy `hep-th/9901001` -> ("hep-th/9901001", 1999, "9901", "hep-th", "9901001")
      - Legacy `math/0304123`   -> ("math/0304123", 2003, "0304", "math", "0304123")
    Returns ("", 0, "", "", "") if unparseable.
    """
    clean = strip_version(raw_id)
    m = MODERN_ID_RE.match(clean)
    if m:
        yy, mm = int(m.group(1)), m.group(2)
        year = 2000 + yy if yy < 90 else 1900 + yy
        return (clean, year, f"{m.group(1)}{mm}", "arxiv", clean)

    m_old = LEGACY_ID_RE.match(clean)
    if m_old:
        arch_full, yy_s, mm_s, seq = m_old.group(1), m_old.group(2), m_old.group(3), m_old.group(4)
        yy = int(yy_s)
        year = 2000 + yy if yy < 90 else 1900 + yy
        # GCS top-level folder uses the archive before any dot (e.g. `math.AG/0304123` -> `math`)
        gcs_arch = arch_full.split(".")[0]
        return (clean, year, f"{yy_s}{mm_s}", gcs_arch, f"{yy_s}{mm_s}{seq}")

    return ("", 0, "", "", "")


def canonicalize_category(cat: str) -> str:
    return LEGACY_CAT_ALIASES.get(cat, cat)


def init_db() -> sqlite3.Connection:
    for d in (ARXIV_DOMAINS_DIR, LATEX_DIR, PDF_DIR, SRC_DIR, BULK_TMPDIR):
        d.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(DB_PATH))
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS papers (
            arxiv_id TEXT PRIMARY KEY,
            primary_category TEXT NOT NULL,
            categories TEXT,
            year INTEGER NOT NULL,
            yymm TEXT NOT NULL,
            latest_version TEXT DEFAULT 'v1',
            title TEXT,
            authors TEXT,
            abstract TEXT,
            pdf_path TEXT,
            pdf_downloaded INTEGER DEFAULT 0,
            has_latex INTEGER DEFAULT 0,
            latex_parquet TEXT,
            src_downloaded INTEGER DEFAULT 0
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS latex_shard_state (
            shard_name TEXT PRIMARY KEY,
            target_count INTEGER NOT NULL,
            matched_count INTEGER NOT NULL,
            updated_at REAL NOT NULL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_papers_cat_yr ON papers(primary_category, year);")
    conn.commit()
    return conn


def build_manifest(conn: sqlite3.Connection) -> None:
    parquets = sorted(META_DIR.glob("*.parquet"))
    if not parquets:
        print(f"!!! No metadata Parquet files found in {META_DIR}. Ensure Stage 20C downloaded secemp9/arxiv-complete.")
        return

    print(
        f"==> [Manifest] Filtering {len(parquets)} metadata Parquet shard(s) for "
        f"{len(TARGET_CATS)} categories (year >= {YEAR_MIN}, modern + pre-2007 old-style IDs)...",
        flush=True,
    )
    dcon = duckdb.connect()
    glob_pat = str(META_DIR / "*.parquet")
    cols = [r[0] for r in dcon.execute(f"DESCRIBE SELECT * FROM read_parquet('{glob_pat}')").fetchall()]
    col_set = {c.lower(): c for c in cols}

    id_col = col_set.get("id") or col_set.get("paper_id") or col_set.get("arxiv_id")
    cat_col = col_set.get("categories") or col_set.get("category")
    title_col = col_set.get("title")
    auth_col = col_set.get("authors")
    abs_col = col_set.get("abstract")
    ver_col = col_set.get("versions") or col_set.get("latest_version") or col_set.get("version")

    if not id_col or not cat_col:
        raise RuntimeError(f"Unexpected metadata columns in {glob_pat}: {cols}")

    sel_parts = [
        f'"{id_col}" AS arxiv_id',
        f'"{cat_col}" AS categories',
        f'"{title_col}" AS title' if title_col else "'' AS title",
        f'"{auth_col}" AS authors' if auth_col else "'' AS authors",
        f'"{abs_col}" AS abstract' if abs_col else "'' AS abstract",
        f'"{ver_col}" AS ver_info' if ver_col else "'v1' AS ver_info",
    ]
    query = f"SELECT {', '.join(sel_parts)} FROM read_parquet('{glob_pat}')"
    cur = dcon.execute(query)

    before_total = conn.execute("SELECT COUNT(*) FROM papers").fetchone()[0]
    processed = 0
    batch = []
    while True:
        rows = cur.fetchmany(20000)
        if not rows:
            break
        for arxiv_id, categories, title, authors, abstract, ver_info in rows:
            if not arxiv_id or not categories:
                continue
            aid, year, yymm, _, _ = parse_arxiv_id(str(arxiv_id))
            if year < YEAR_MIN or not yymm:
                continue
            cat_str = " ".join(categories) if isinstance(categories, list) else str(categories)
            cat_tokens = cat_str.split()
            if not cat_tokens:
                continue
            primary = canonicalize_category(cat_tokens[0])
            if primary not in TARGET_CATS:
                continue

            # Resolve latest version tag (e.g. v1, v2, ...)
            latest_ver = "v1"
            if isinstance(ver_info, list) and ver_info:
                last = ver_info[-1]
                if isinstance(last, dict) and "version" in last:
                    latest_ver = str(last["version"])
                elif isinstance(last, str) and last.startswith("v"):
                    latest_ver = last
            elif isinstance(ver_info, str):
                m_v = re.findall(r"v\d+", ver_info)
                if m_v:
                    latest_ver = m_v[-1]

            # Safe filename replaces '/' -> '_' for legacy pre-2007 IDs (e.g. hep-th_9901001v1.pdf)
            safe_aid = aid.replace("/", "_")
            pdf_path = PDF_DIR / primary / yymm / f"{safe_aid}{latest_ver}.pdf"
            auth_str = ", ".join(authors) if isinstance(authors, list) else str(authors or "")
            batch.append(
                (
                    aid,
                    primary,
                    cat_str,
                    year,
                    yymm,
                    latest_ver,
                    " ".join(str(title or "").split()),
                    auth_str[:1500],
                    " ".join(str(abstract or "").split()),
                    str(pdf_path),
                )
            )
            if len(batch) >= 5000:
                conn.executemany(
                    """
                    INSERT OR IGNORE INTO papers
                    (arxiv_id, primary_category, categories, year, yymm, latest_version, title, authors, abstract, pdf_path)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    batch,
                )
                conn.commit()
                processed += len(batch)
                batch.clear()
    if batch:
        conn.executemany(
            """
            INSERT OR IGNORE INTO papers
            (arxiv_id, primary_category, categories, year, yymm, latest_version, title, authors, abstract, pdf_path)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            batch,
        )
        conn.commit()
        processed += len(batch)

    after_total = conn.execute("SELECT COUNT(*) FROM papers").fetchone()[0]
    pre2012_total = conn.execute("SELECT COUNT(*) FROM papers WHERE year < 2012").fetchone()[0]
    print(
        f"    -> Manifest ready at {DB_PATH}: {after_total:,d} total papers "
        f"(+{after_total - before_total:,d} newly added | {pre2012_total:,d} pre-2012 | {processed:,d} matched rows).",
        flush=True,
    )


def harvest_latex_parquet(conn: sqlite3.Connection, force_rescan: bool = False) -> None:
    target_ids = {r[0] for r in conn.execute("SELECT arxiv_id FROM papers")}
    if not target_ids:
        print("!!! Manifest is empty; run --manifest first.")
        return

    target_cnt = len(target_ids)
    done_shards = {
        r[0]: r[1]
        for r in conn.execute("SELECT shard_name, target_count FROM latex_shard_state")
    }
    print(
        f"==> [LaTeX Parquet] Streaming & filtering scholarweave/arxiv-latex for {target_cnt:,d} target IDs "
        f"(force_rescan={force_rescan})...",
        flush=True,
    )
    api = HfApi()
    try:
        repo_files = [f for f in api.list_repo_files("scholarweave/arxiv-latex", repo_type="dataset") if f.endswith(".parquet")]
    except Exception as exc:
        print(f"    [WARN] Could not list scholarweave/arxiv-latex: {exc}")
        return

    # Save target IDs once into a DuckDB-readable temp parquet for fast inner-joins
    dcon = duckdb.connect()
    ids_parquet = BULK_TMPDIR / "target_arxiv_ids.parquet"
    conn.execute("PRAGMA temp_store = FILE;")
    id_list = [(aid,) for aid in target_ids]
    dcon.execute("CREATE TABLE target_ids (clean_id VARCHAR)")
    dcon.executemany("INSERT INTO target_ids VALUES (?)", id_list)
    dcon.execute(f"COPY target_ids TO '{ids_parquet}' (FORMAT PARQUET)")

    for idx, rf in enumerate(sorted(repo_files), 1):
        out_shard = LATEX_DIR / f"domain_{Path(rf).name}"
        prev_cnt = done_shards.get(rf)
        # Skip ONLY if this exact manifest size was already filtered through this shard (handles 2012->1991 backfill cleanly!)
        if not force_rescan and prev_cnt == target_cnt and (out_shard.exists() or prev_cnt is not None):
            continue
        tmp_dl_dir = Path(tempfile.mkdtemp(prefix="arxiv_tex_", dir=str(BULK_TMPDIR)))
        tmp_out = out_shard.with_suffix(".parquet.part")
        try:
            local_shard = hf_hub_download(
                repo_id="scholarweave/arxiv-latex",
                filename=rf,
                repo_type="dataset",
                local_dir=str(tmp_dl_dir),
            )
            cols = [r[0] for r in dcon.execute(f"DESCRIBE SELECT * FROM read_parquet('{local_shard}')").fetchall()]
            col_map = {c.lower(): c for c in cols}
            id_c = col_map.get("arxiv_id") or col_map.get("id") or col_map.get("paper_id")
            if not id_c:
                continue
            # Normalize both modern (`2401.12345v2`) and legacy (`hep-th_9901001` or `hep-th/9901001`) IDs
            dcon.execute(
                f"""
                COPY (
                    SELECT s.*
                    FROM read_parquet('{local_shard}') s
                    INNER JOIN read_parquet('{ids_parquet}') t
                      ON replace(regexp_replace(CAST(s."{id_c}" AS VARCHAR), 'v[0-9]+$', ''), '_', '/') = t.clean_id
                ) TO '{tmp_out}' (FORMAT PARQUET, COMPRESSION ZSTD)
                """
            )
            matched_ids = dcon.execute(
                f"SELECT replace(regexp_replace(CAST(\"{id_c}\" AS VARCHAR), 'v[0-9]+$', ''), '_', '/') FROM read_parquet('{tmp_out}')"
            ).fetchall()
            if matched_ids:
                tmp_out.replace(out_shard)
                conn.executemany(
                    "UPDATE papers SET has_latex = 1, latex_parquet = ? WHERE arxiv_id = ?",
                    [(str(out_shard), m[0]) for m in matched_ids],
                )
            else:
                tmp_out.unlink(missing_ok=True)
            conn.execute(
                "INSERT OR REPLACE INTO latex_shard_state VALUES (?, ?, ?, ?)",
                (rf, target_cnt, len(matched_ids), time.time()),
            )
            conn.commit()
            print(f"    [{idx}/{len(repo_files)}] {rf} -> {len(matched_ids):,d} domain papers saved.", flush=True)
        except Exception as exc:
            tmp_out.unlink(missing_ok=True)
            print(f"    [WARN] Shard {rf} skipped: {exc}", flush=True)
        finally:
            shutil.rmtree(tmp_dl_dir, ignore_errors=True)


def build_gcs_pdf_urls(aid: str, yymm: str, ver: str) -> list[str]:
    """Return ordered list of public GCS HTTPS PDF URLs for modern AND legacy pre-2007 arXiv IDs."""
    _, _, parsed_yymm, gcs_arch, gcs_num = parse_arxiv_id(aid)
    ym = parsed_yymm or yymm
    if gcs_arch == "arxiv" or "/" not in aid:
        return [
            f"https://storage.googleapis.com/arxiv-dataset/arxiv/arxiv/pdf/{ym}/{aid}{ver}.pdf",
            f"https://storage.googleapis.com/arxiv-dataset/arxiv/arxiv/pdf/{ym}/{aid}v1.pdf",
        ]
    urls = [
        f"https://storage.googleapis.com/arxiv-dataset/arxiv/{gcs_arch}/pdf/{ym}/{gcs_num}{ver}.pdf",
        f"https://storage.googleapis.com/arxiv-dataset/arxiv/{gcs_arch}/pdf/{ym}/{gcs_num}v1.pdf",
    ]
    if gcs_arch in LEGACY_MATH_ARCHIVES:
        urls.extend([
            f"https://storage.googleapis.com/arxiv-dataset/arxiv/math/pdf/{ym}/{gcs_num}{ver}.pdf",
            f"https://storage.googleapis.com/arxiv-dataset/arxiv/math/pdf/{ym}/{gcs_num}v1.pdf",
        ])
    return urls


def _download_gcs_pdf(row: tuple[str, str, str, str]) -> tuple[str, int]:
    aid, yymm, ver, dest_str = row
    dest = Path(dest_str)
    if dest.exists() and dest.stat().st_size > 4096:
        return (aid, 1)
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".pdf.part")

    urls = build_gcs_pdf_urls(aid, yymm, ver)
    for url in urls:
        req = urllib.request.Request(url, headers={"User-Agent": "OffGridResearchLab/1.0"})
        for attempt in range(2):
            try:
                with urllib.request.urlopen(req, timeout=45) as resp, open(tmp, "wb") as f:
                    shutil.copyfileobj(resp, f)
                if tmp.stat().st_size > 4096:
                    tmp.replace(dest)
                    return (aid, 1)
            except Exception:
                time.sleep(0.6 * (attempt + 1))
    tmp.unlink(missing_ok=True)
    return (aid, 0)


def download_pdfs(conn: sqlite3.Connection) -> None:
    pending = conn.execute(
        "SELECT arxiv_id, yymm, latest_version, pdf_path FROM papers WHERE pdf_downloaded = 0 ORDER BY year DESC"
    ).fetchall()
    print(f"==> [PDFs] Downloading {len(pending):,d} pending camera-ready PDFs from public GCS arxiv-dataset ({PDF_WORKERS} workers)...", flush=True)
    if not pending:
        return
    done = 0
    ok_batch = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=PDF_WORKERS) as ex:
        for aid, ok in ex.map(_download_gcs_pdf, pending):
            if ok:
                ok_batch.append((aid,))
            done += 1
            if len(ok_batch) >= 250:
                conn.executemany("UPDATE papers SET pdf_downloaded = 1 WHERE arxiv_id = ?", ok_batch)
                conn.commit()
                ok_batch.clear()
            if done % 2500 == 0 or done == len(pending):
                print(f"    PDF progress: {done:,d}/{len(pending):,d}", flush=True)
    if ok_batch:
        conn.executemany("UPDATE papers SET pdf_downloaded = 1 WHERE arxiv_id = ?", ok_batch)
        conn.commit()


def harvest_source_tarballs(conn: sqlite3.Connection) -> None:
    """Optional Bundle 3: Download raw arXiv e-print source tarballs w/ figures (rate-limited)."""
    pending = conn.execute(
        "SELECT arxiv_id, primary_category, yymm FROM papers WHERE src_downloaded = 0 ORDER BY year DESC"
    ).fetchall()
    print(f"==> [Raw Source Tarballs] Fetching {len(pending):,d} e-print tarballs (respects 3.1s arXiv rate limit)...", flush=True)
    for idx, (aid, pcat, yymm) in enumerate(pending, 1):
        safe_aid = aid.replace("/", "_")
        dest = SRC_DIR / pcat / yymm / f"{safe_aid}.tar.gz"
        if dest.exists() and dest.stat().st_size > 512:
            conn.execute("UPDATE papers SET src_downloaded = 1 WHERE arxiv_id = ?", (aid,))
            continue
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = dest.with_suffix(".part")
        req = urllib.request.Request(
            f"https://export.arxiv.org/e-print/{aid}",
            headers={"User-Agent": "OffGridResearchLab/1.0 (local-academic-archive)"},
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as resp, open(tmp, "wb") as f:
                shutil.copyfileobj(resp, f)
            if tmp.stat().st_size > 256:
                tmp.replace(dest)
                conn.execute("UPDATE papers SET src_downloaded = 1 WHERE arxiv_id = ?", (aid,))
        except Exception:
            tmp.unlink(missing_ok=True)
        if idx % 100 == 0:
            conn.commit()
            print(f"    Source tarball progress: {idx:,d}/{len(pending):,d}", flush=True)
        time.sleep(3.1)
    conn.commit()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", action="store_true")
    parser.add_argument("--latex", action="store_true")
    parser.add_argument("--rescan-latex", action="store_true", help="Force re-filtering all LaTeX shards")
    parser.add_argument("--pdfs", action="store_true")
    parser.add_argument("--src", action="store_true")
    args = parser.parse_args()

    conn = init_db()
    if args.manifest:
        build_manifest(conn)
    if args.latex or args.rescan_latex:
        harvest_latex_parquet(conn, force_rescan=args.rescan_latex)
    if args.pdfs:
        download_pdfs(conn)
    if args.src:
        harvest_source_tarballs(conn)
    conn.close()


if __name__ == "__main__":
    main()
PYEOF

  # 20E. Write Compartmentalized, Checkpointed, Dual-GPU BF16 gRPC Qdrant Indexer for the 15-Year arXiv Vault
  cat << 'PYEOF' > "$LIB_ROOT/index_arxiv_domains.py"
#!/usr/bin/env python3
"""
Compartmentalized, Checkpointed, Low-RAM, Dual-GPU BF16 Qdrant Indexer for the
15-Year (2012-2026) 36-Category arXiv Vault (~1.01M-1.25M papers).

- NEVER deletes an existing 'arxiv_qft_ag_hott_2012_2026' collection unless `--reset` is passed.
- Checkpoints every indexed `arxiv_id` in SQLite WAL ($LIB_ROOT/index_state.sqlite, table
  `arxiv_papers_done`) AFTER Qdrant upsert succeeds -> safe to Ctrl+C or recover from crash
  with ZERO repeated work!
- Uses BF16 on ROCm GPU + max_seq_length=1024 + batch_size=256 + Qdrant gRPC (`prefer_grpc=True`)
  + `wait=False` + deferred HNSW (`indexing_threshold=0` during bulk upload, restored to `20000`
  via `--finalize-hnsw`) so both AMD R9700 GPUs run at peak throughput with flat ~4-6 GB RAM.
- Supports `--shard <i/N>`, `--category <cat>`, and `--year-min <yr>` for flexible compartmental runs.
"""
import argparse
import gc
import os
import resource
import signal
import sqlite3
import time
import uuid
from pathlib import Path

import torch
from qdrant_client import QdrantClient, models
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains"))
DB_PATH = ARXIV_DOMAINS_DIR / "manifest.sqlite"
STATE_DB = LIB_ROOT / "index_state.sqlite"
QDRANT_URL = os.environ.get("QDRANT_URL", "http://127.0.0.1:6333")
COLLECTION = "arxiv_qft_ag_hott_2012_2026"

_STOP_REQUESTED = False


def _handle_signal(signum, _frame):
    global _STOP_REQUESTED
    _STOP_REQUESTED = True
    print(f"\n[{ts()}] [SIGNAL {signum}] Graceful stop requested — finishing active batch & committing checkpoint...", flush=True)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def rss_gb() -> float:
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024.0 * 1024.0)


def fmt_eta(seconds: float) -> str:
    if seconds <= 0 or seconds > 86400 * 14:
        return "--"
    m, s = divmod(int(seconds), 60)
    h, m = divmod(m, 60)
    return f"{h}h{m:02d}m" if h else f"{m}m{s:02d}s"


def init_state_db() -> sqlite3.Connection:
    STATE_DB.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(STATE_DB), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA busy_timeout=60000;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS arxiv_papers_done (
            arxiv_id TEXT PRIMARY KEY,
            primary_category TEXT NOT NULL,
            year INTEGER NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_arxiv_done_cat ON arxiv_papers_done(primary_category);")
    conn.commit()
    return conn


def make_qdrant_client() -> QdrantClient:
    try:
        return QdrantClient(url=QDRANT_URL, prefer_grpc=True, timeout=120)
    except Exception:
        return QdrantClient(url=QDRANT_URL, prefer_grpc=False, timeout=120)


def ensure_collection(client: QdrantClient, reset: bool, defer_hnsw: bool) -> None:
    if reset and client.collection_exists(COLLECTION):
        print(f"[{ts()}] --reset requested: deleting existing '{COLLECTION}' collection...", flush=True)
        client.delete_collection(COLLECTION)
    if not client.collection_exists(COLLECTION):
        try:
            opt_cfg = models.OptimizersConfigDiff(indexing_threshold=0) if defer_hnsw else None
            client.create_collection(
                collection_name=COLLECTION,
                vectors_config=models.VectorParams(
                    size=1024,
                    distance=models.Distance.COSINE,
                    on_disk=True,
                ),
                quantization_config=models.ScalarQuantization(
                    scalar=models.ScalarQuantizationConfig(
                        type=models.ScalarType.INT8,
                        quantile=0.99,
                        always_ram=True,
                    )
                ),
                optimizers_config=opt_cfg,
            )
            client.create_payload_index(COLLECTION, "primary_category", models.PayloadSchemaType.KEYWORD)
            client.create_payload_index(COLLECTION, "year", models.PayloadSchemaType.INTEGER)
            print(
                f"[{ts()}] Created collection '{COLLECTION}' (on_disk=True, INT8 in RAM, "
                f"deferred_hnsw={defer_hnsw}, payload indexes=primary_category,year)",
                flush=True,
            )
        except Exception as exc:
            if not client.collection_exists(COLLECTION):
                raise exc
    elif defer_hnsw:
        try:
            client.update_collection(
                collection_name=COLLECTION,
                optimizer_config=models.OptimizersConfigDiff(indexing_threshold=0),
            )
        except Exception:
            pass


def finalize_hnsw(client: QdrantClient) -> None:
    if not client.collection_exists(COLLECTION):
        print(f"[{ts()}] Collection '{COLLECTION}' does not exist; nothing to finalize.", flush=True)
        return
    client.update_collection(
        collection_name=COLLECTION,
        optimizer_config=models.OptimizersConfigDiff(indexing_threshold=20000),
    )
    info = client.get_collection(COLLECTION)
    print(
        f"[{ts()}] Restored HNSW indexing_threshold=20000 on '{COLLECTION}' "
        f"(points={info.points_count:,d}, status={info.status}). Qdrant will optimize segments in background.",
        flush=True,
    )


def upsert_with_retry(client: QdrantClient, pts: list[models.PointStruct], retries: int = 5) -> None:
    for attempt in range(retries):
        try:
            client.upsert(collection_name=COLLECTION, points=pts, wait=False)
            return
        except Exception as exc:
            if attempt + 1 == retries:
                raise
            wait_s = 2.0 * (attempt + 1)
            print(f"[{ts()}] [WARN] Qdrant upsert retry {attempt+1}/{retries} after {wait_s:.0f}s ({exc})", flush=True)
            time.sleep(wait_s)


def main() -> None:
    signal.signal(signal.SIGINT, _handle_signal)
    signal.signal(signal.SIGTERM, _handle_signal)

    ap = argparse.ArgumentParser(description="Resumable, Dual-GPU BF16 arXiv Domain Qdrant Indexer")
    ap.add_argument("--shard", default="0/1", help="Deterministic rowid shard i/N for multi-GPU workers (e.g. 0/2, 1/2)")
    ap.add_argument("--category", default="", help="Optional single primary_category filter (e.g. math.AG, hep-th)")
    ap.add_argument("--year-min", type=int, default=0, help="Optional minimum year filter (e.g. 2020)")
    ap.add_argument("--batch-size", type=int, default=int(os.environ.get("ARXIV_EMBED_BATCH", "256")))
    ap.add_argument("--window-size", type=int, default=int(os.environ.get("ARXIV_WINDOW_SIZE", "512")))
    ap.add_argument("--max-seq-len", type=int, default=int(os.environ.get("ARXIV_MAX_SEQ_LEN", "1024")))
    ap.add_argument("--no-defer-hnsw", action="store_true", help="Keep live HNSW indexing active during bulk load")
    ap.add_argument("--finalize-hnsw", action="store_true", help="Restore indexing_threshold=20000 after bulk shards finish and exit")
    ap.add_argument("--reset", action="store_true", help="Wipe collection + checkpoint DB before indexing")
    args = ap.parse_args()

    client = make_qdrant_client()
    if args.finalize_hnsw:
        finalize_hnsw(client)
        return

    if not DB_PATH.exists():
        raise SystemExit(f"arXiv domains manifest DB missing: {DB_PATH}. Run Stage 20C (--manifest) first.")

    shard_idx, shard_total = (int(x) for x in args.shard.split("/"))
    assert 0 <= shard_idx < shard_total
    tag = f"[arXiv Shard {shard_idx+1}/{shard_total}]"

    state_conn = init_state_db()
    if args.reset and shard_idx == 0:
        state_conn.execute("DELETE FROM arxiv_papers_done")
        state_conn.commit()

    ensure_collection(client, reset=(args.reset and shard_idx == 0), defer_hnsw=(not args.no_defer_hnsw))

    # Load already-indexed arXiv IDs (~1M short strings = ~90 MB RAM) for O(1) skip
    done_ids = {r[0] for r in state_conn.execute("SELECT arxiv_id FROM arxiv_papers_done")}

    where_clauses = ["(rowid % ?) = ?"]
    params: list = [shard_total, shard_idx]
    if args.category.strip():
        where_clauses.append("primary_category = ?")
        params.append(args.category.strip())
    if args.year_min > 0:
        where_clauses.append("year >= ?")
        params.append(args.year_min)
    where_sql = " AND ".join(where_clauses)

    mconn = sqlite3.connect(str(DB_PATH), timeout=120)
    shard_total_rows = mconn.execute(f"SELECT COUNT(*) FROM papers WHERE {where_sql}", params).fetchone()[0]
    already_in_shard = 0
    if done_ids:
        cur_chk = mconn.execute(f"SELECT arxiv_id FROM papers WHERE {where_sql}", params)
        while True:
            chunk = cur_chk.fetchmany(50000)
            if not chunk:
                break
            already_in_shard += sum(1 for (aid,) in chunk if aid in done_ids)
    pending_total = max(0, shard_total_rows - already_in_shard)

    print(
        f"[{ts()}] {tag} Checkpoint summary: {shard_total_rows:,d} shard papers | "
        f"{already_in_shard:,d} ALREADY indexed (skipped) | {pending_total:,d} remaining",
        flush=True,
    )
    if pending_total == 0:
        print(f"[{ts()}] {tag} Nothing to do — all papers in this shard are already checkpointed!", flush=True)
        mconn.close()
        state_conn.close()
        return

    model_path = MODELS_DIR / "embeddings/bge-m3"
    use_bf16 = torch.cuda.is_available()
    model_kwargs = {"torch_dtype": torch.bfloat16} if use_bf16 else {}
    embedder = SentenceTransformer(
        str(model_path) if model_path.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
    )
    embedder.max_seq_length = args.max_seq_len
    print(
        f"[{ts()}] {tag} Loaded bge-m3 on device={embedder.device} (bf16={use_bf16}, "
        f"batch={args.batch_size}, window={args.window_size}, max_seq={args.max_seq_len}, RAM={rss_gb():.1f} GB)",
        flush=True,
    )

    cur = mconn.execute(
        f"SELECT arxiv_id, primary_category, categories, year, title, abstract, pdf_path, latex_parquet "
        f"FROM papers WHERE {where_sql} ORDER BY year DESC, rowid ASC",
        params,
    )

    t_start = time.time()
    last_log_t = t_start
    indexed_now = 0
    windows_done = 0

    buf_texts: list[str] = []
    buf_payloads: list[dict] = []
    buf_ckpt: list[tuple[str, str, int, float]] = []

    def flush_window() -> None:
        nonlocal indexed_now, windows_done
        if not buf_texts:
            return
        vecs = embedder.encode(
            buf_texts,
            batch_size=args.batch_size,
            normalize_embeddings=True,
            show_progress_bar=False,
        )
        pts = [
            models.PointStruct(
                id=str(uuid.uuid5(uuid.NAMESPACE_URL, f"arxiv:{p['arxiv_id']}")),
                vector=v.tolist(),
                payload=p,
            )
            for p, v in zip(buf_payloads, vecs)
        ]
        for s in range(0, len(pts), 256):
            upsert_with_retry(client, pts[s : s + 256])

        state_conn.executemany(
            "INSERT OR REPLACE INTO arxiv_papers_done VALUES (?, ?, ?, ?)",
            buf_ckpt,
        )
        state_conn.commit()

        indexed_now += len(buf_texts)
        windows_done += 1
        del vecs, pts
        buf_texts.clear()
        buf_payloads.clear()
        buf_ckpt.clear()

        if windows_done % 40 == 0:
            gc.collect()
            if torch.cuda.is_available():
                torch.cuda.empty_cache()

    while not _STOP_REQUESTED:
        rows = cur.fetchmany(2048)
        if not rows:
            break
        for aid, pcat, cats, yr, title, abstract, pdf_path, tex_pq in rows:
            if _STOP_REQUESTED:
                break
            if aid in done_ids:
                continue
            doc_text = f"{title}\nCategories: {cats}\nAbstract: {abstract}"
            buf_texts.append(doc_text)
            buf_payloads.append(
                {
                    "arxiv_id": aid,
                    "primary_category": pcat,
                    "categories": cats,
                    "year": int(yr),
                    "title": title,
                    "pdf_path": pdf_path,
                    "latex_parquet": tex_pq or "",
                    "text": doc_text[:2000],
                }
            )
            buf_ckpt.append((aid, pcat, int(yr), time.time()))

            if len(buf_texts) >= args.window_size:
                flush_window()
                now = time.time()
                if now - last_log_t >= 10.0:
                    elapsed = max(0.1, now - t_start)
                    rate = indexed_now / elapsed
                    eta = (pending_total - indexed_now) / rate if rate > 0 else 0.0
                    pct = 100.0 * indexed_now / max(1, pending_total)
                    print(
                        f"[{ts()}] {tag} {indexed_now:,d}/{pending_total:,d} ({pct:5.1f}%) | "
                        f"{rate:5.0f} papers/s | ETA {fmt_eta(eta)} | RAM {rss_gb():.1f} GB",
                        flush=True,
                    )
                    last_log_t = now

    flush_window()
    mconn.close()
    state_conn.close()

    status = "PAUSED cleanly (resume anytime)" if _STOP_REQUESTED else "COMPLETE"
    print(
        f"[{ts()}] {tag} >>> {status}: +{indexed_now:,d} papers indexed in {fmt_eta(time.time() - t_start)}.",
        flush=True,
    )


if __name__ == "__main__":
    main()
PYEOF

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
# ==============================================================================
# STAGE 21: FULL 2D VISION, 3D MESHES/CAD/SCENES, COMBINATORIAL GEOMETRY & GRAPHS
#   Stored strictly on 12 TB HDD ($DATASETS_DIR/12_vision_3d_geom_graphs)
#   All downloads are resumable per-file via hf download / git clone.
#   Tip: Export HF_TOKEN to also unlock gated ImageNet-1K (~150 GB) & ShapeNetCore (~40 GB).
# ==============================================================================
if [[ "$STAGE_VISION_3D_COMBINATORIAL" -eq 1 ]]; then
  echo ">>> [Stage 21/21] Downloading Full 2D Vision, 3D Geometry/CAD, Combinatorial Polytopes & Graph Structures -> 12 TB HDD..."
  # shellcheck disable=SC1091
  source "$SSD_ROOT/envs/ml-core/bin/activate"
  export HF_HUB_ENABLE_HF_TRANSFER=1
  export HF_XET_HIGH_PERFORMANCE=1
  export TMPDIR="$BULK_TMPDIR"

  V3D_DIR="$DATASETS_DIR/12_vision_3d_geom_graphs"

  # --- 21A. 2D Images, Camera Geometry, 2D Vector/CAD Sketches & Visual Geometry VQA ---
  if [[ "$STAGE_21A_2D_VISION" -eq 1 ]]; then
    echo "    [Stage 21A] Downloading 2D Vision, Camera Geometry, 2D CAD Sketches & Visual Math/Geometry..."
    cd "$V3D_DIR/01_2d_vision_sketches"

    # Multi-object natural scenes (COCO Karpathy split, ~20-25 GB)
    hf download --repo-type dataset yerevann/coco-karpathy \
      --local-dir "$V3D_DIR/01_2d_vision_sketches/coco-karpathy" || true

    # 27,574 indoor/outdoor images with exact monocular camera parameters (roll, pitch, FoV, up/latitude fields)
    hf download --repo-type dataset KangLiao/ADE20K-Camera \
      --local-dir "$V3D_DIR/01_2d_vision_sketches/ADE20K-Camera" || true

    # Visual Euclidean/plane geometry VQA & multimodal math diagrams (for NemoChonk Profile B vision)
    hf download --repo-type dataset hiyouga/geometry3k \
      --local-dir "$V3D_DIR/01_2d_vision_sketches/geometry3k" || true
    hf download --repo-type dataset AI4Math/MathVista \
      --local-dir "$V3D_DIR/01_2d_vision_sketches/MathVista" || true

    # 2D parametric CAD geometric constraint graphs (SketchGraphs repo + loader)
    [[ -d SketchGraphs ]] || git clone --depth 1 https://github.com/PrincetonLIPS/SketchGraphs.git || true

    # Gated: ImageNet-1K (~150 GB) — requires accepting license on HF & setting HF_TOKEN
    if [[ -n "$HF_TOKEN" ]]; then
      echo "    [Stage 21A] HF_TOKEN detected: downloading ILSVRC/imagenet-1k (~150 GB)..."
      hf download --repo-type dataset ILSVRC/imagenet-1k \
        --local-dir "$V3D_DIR/01_2d_vision_sketches/imagenet-1k" || true
    else
      echo "    [Stage 21A] Skipping gated ILSVRC/imagenet-1k (set HF_TOKEN after accepting license on HF to include)."
    fi
  else
    echo "    [Stage 21A] Skipped (STAGE_21A_2D_VISION=0)"
  fi

  # --- 21B. 3D Meshes, Exact CAD / B-Rep Programs & Calibrated 3D Scenes ---
  if [[ "$STAGE_21B_3D_MESHES_SCENES" -eq 1 ]]; then
    echo "    [Stage 21B] Downloading 3D Meshes (Thingi10K, GSO), CADBench, ShapeNetCore & ScanNet-Depth..."
    cd "$V3D_DIR/02_3d_meshes_cad_scenes"

    # Thingi10K: 10,000 real-world 3D-printing .stl meshes w/ topological quality annotations (~70.3 GB)
    hf download --repo-type dataset Thingi10K/Thingi10K \
      --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/Thingi10K" || true

    # Google Scanned Objects: 1,030 laser-scanned real objects in normalized .glb WebDataset shards (~12 GB)
    hf download --repo-type dataset hugging-3d/google-scanned-objects \
      --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/google-scanned-objects" || true

    # CADBench: 18,000 multimodal CAD program generation samples (DeepCAD/Fusion360/ABC/MCB/Objaverse, ~1.52 GB)
    hf download --repo-type dataset DeCoDELab/CADBench \
      --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/CADBench" || true

    # ScanNet-Depth-DA3-Aligned: ~1,468 indoor 3D scenes with scale-aligned float32 depth + camera poses (~80-150 GB)
    hf download --repo-type dataset KangLiao/ScanNet-Depth-DA3-Aligned \
      --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/ScanNet-Depth-DA3-Aligned" || true

    # Gated: ShapeNetCore (~35-40 GB) — requires accepting license on HF & setting HF_TOKEN
    if [[ -n "$HF_TOKEN" ]]; then
      echo "    [Stage 21B] HF_TOKEN detected: downloading ShapeNet/ShapeNetCore (~40 GB)..."
      hf download --repo-type dataset ShapeNet/ShapeNetCore \
        --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/ShapeNetCore" || true
    else
      echo "    [Stage 21B] Skipping gated ShapeNet/ShapeNetCore (set HF_TOKEN after accepting license on HF to include)."
    fi
  else
    echo "    [Stage 21B] Skipped (STAGE_21B_3D_MESHES_SCENES=0)"
  fi

  # --- 21C. Combinatorial & Mathematical Geometric Structures (Polytopes, 3-Spheres, Triangulations) ---
  if [[ "$STAGE_21C_COMBINATORIAL_GEOM" -eq 1 ]]; then
    echo "    [Stage 21C] Downloading 474M 4D Reflexive Polytopes (Kreuzer-Skarke) & Combinatorial Polytope/Sphere Data..."
    cd "$V3D_DIR/03_combinatorial_geometry"

    # Full Kreuzer-Skarke 4D reflexive lattice polytope database (474M rows in Parquet, queryable via DuckDB/CYTools)
    hf download --repo-type dataset calabi-yau-data/polytopes-4d \
      --local-dir "$V3D_DIR/03_combinatorial_geometry/polytopes-4d" || true

    # Complete classifications of combinatorial 3-spheres, 4-polytopes up to 9 vertices, and equiareal triangulations
    [[ -d polytope-data ]] || git clone --depth 1 https://github.com/mo271/polytope-data.git || true
  else
    echo "    [Stage 21C] Skipped (STAGE_21C_COMBINATORIAL_GEOM=0)"
  fi

  # --- 21D. Combinatorial & Geometric Graph Structures (OGB, TUDataset, 1-WL+ Expressivity) ---
  if [[ "$STAGE_21D_GRAPHS_TOPOLOGY" -eq 1 ]]; then
    echo "    [Stage 21D] Downloading Graph Structure Suites (OGB, graphs-datasets/TUDataset, BREC Expressivity)..."
    cd "$V3D_DIR/04_graph_structures"

    # Open Graph Benchmark (OGB) graph-level molecular, protein & AST code-graph benchmarks
    for ogb_ds in ogbg-molhiv ogbg-molpcba ogbg-ppa ogbg-code2; do
      hf download --repo-type dataset "OGB/${ogb_ds}" \
        --local-dir "$V3D_DIR/04_graph_structures/OGB/${ogb_ds}" || true
    done

    # Canonical combinatorial, structural, 2D superpixel & 3D molecular graph datasets (CSL, ZINC, PROTEINS, etc.)
    for g_ds in ZINC CSL MUTAG PROTEINS IMDB-BINARY AIDS AQSOL MNIST CIFAR10 reddit_threads twitch_egos; do
      hf download --repo-type dataset "graphs-datasets/${g_ds}" \
        --local-dir "$V3D_DIR/04_graph_structures/graphs-datasets/${g_ds}" || true
    done

    # BREC: 400 pairs of non-isomorphic graphs for testing GNN expressivity beyond 1-WL (regular, strongly regular, 4-vertex, CFI)
    [[ -d BREC ]] || git clone --depth 1 https://github.com/GraphPKU/BREC.git || true
  else
    echo "    [Stage 21D] Skipped (STAGE_21D_GRAPHS_TOPOLOGY=0)"
  fi

  deactivate
fi

# ==============================================================================
# STAGE 22: GAME CREATION & 3D EXPERIENCE PIPELINE (BLENDER 5.2 LTS + UE 5.9 + MCPs)
#   - Blender 5.2 LTS (dynamic official Linux tarball) + HIP/ROCm GPU ready
#   - Offline `mcp-for-blender` (formerly `blender-mcp`) in dedicated uv venv + addon
#   - Unreal Engine 5 Linux runtime/Vulkan deps + automatic extraction of Epic's
#     Linux_Unreal_Engine_5.*.zip from $CACHE_ROOT/installers/ (or $UE5_ZIP_PATH)
#   - Dual UE5 MCP support:
#       1. Native Epic `Unreal MCP` (built into UE 5.8 / 5.9+, local HTTP endpoint)
#       2. Open-source `ChiR24/Unreal_mcp` (`EngineWire`) cloned offline for UE 5.0-5.7+
#   - Dedicated `/srv/lab/gamedev-workspace` with Kilo Code / VS Code MCP configs,
#     `game-architect` custom mode (tuned for NemoChonk 95B Profile A & B Vision),
#     and helper scripts (`launch-blender-mcp.sh`, `new-offline-gamedev-project.sh`)
# ==============================================================================
if [[ "$STAGE_GAMEDEV_UE5_BLENDER" -eq 1 ]]; then
  echo ">>> [Stage 22/22] Setting up Game Creation & 3D Experience Pipeline (Blender 5.2 LTS + UE5 + MCPs)..."

  # --- 22A. Blender 5.2 LTS (Official Linux Binary) + Offline `mcp-for-blender` ---
  if [[ "$STAGE_22A_BLENDER_AND_MCP" -eq 1 ]]; then
    echo "    [Stage 22A] Installing Blender 5.2 LTS & offline mcp-for-blender connector..."
    mkdir -p "$BLENDER_DIR" "$CACHE_ROOT/installers/blender"

    if [[ ! -x "$BLENDER_DIR/blender" ]]; then
      BLENDER_URL=""
      for series in "Blender5.2" "Blender4.5" "Blender4.2"; do
        base_url="https://download.blender.org/release/${series}/"
        tar_name="$(curl -fsSL --connect-timeout 15 "$base_url" 2>/dev/null \
          | grep -oE 'href="blender-[0-9]+\.[0-9]+\.[0-9]+-linux-x64\.tar\.xz"' \
          | sed -E 's/^href="//; s/"$//' \
          | sort -V \
          | tail -n 1 || true)"
        if [[ -n "$tar_name" ]]; then
          BLENDER_URL="${base_url}${tar_name}"
          break
        fi
      done

      if [[ -n "$BLENDER_URL" ]]; then
        BLENDER_TAR="$CACHE_ROOT/installers/blender/$(basename "$BLENDER_URL")"
        echo "      Downloading official Blender LTS: $BLENDER_URL"
        aria2c -c -x 8 -s 8 -d "$CACHE_ROOT/installers/blender" -o "$(basename "$BLENDER_URL")" "$BLENDER_URL"
        echo "      Extracting Blender -> $BLENDER_DIR"
        tar -xf "$BLENDER_TAR" -C "$BLENDER_DIR" --strip-components=1
        ln -sfn "$BLENDER_DIR/blender" "$TOOLCHAINS_ROOT/bin/blender"
        echo "      [OK] Installed $("$BLENDER_DIR/blender" --version | head -n 1)"
      else
        echo "      [WARN] Could not resolve Blender tarball from download.blender.org; falling back to apt blender."
        sudo apt-get install -y blender || true
      fi
    else
      ln -sfn "$BLENDER_DIR/blender" "$TOOLCHAINS_ROOT/bin/blender"
      echo "      [OK] Blender already installed: $("$BLENDER_DIR/blender" --version | head -n 1)"
    fi

    # Install `mcp-for-blender` (formerly `blender-mcp`) into a dedicated offline uv venv
    # so Kilo Code launches the binary directly with ZERO runtime `uvx` network lookups!
    [[ -d "$SSD_ROOT/envs/gamedev-mcp" ]] || uv venv "$SSD_ROOT/envs/gamedev-mcp" --python 3.12
    uv pip install --python "$SSD_ROOT/envs/gamedev-mcp/bin/python" mcp-for-blender || \
      uv pip install --python "$SSD_ROOT/envs/gamedev-mcp/bin/python" blender-mcp || true

    # Clone upstream repo for offline reference & addon source backup
    cd "$SSD_ROOT/agents/repos"
    [[ -d mcp-for-blender ]] || git clone --depth 1 https://github.com/ahujasid/mcp-for-blender.git || true

    # Auto-install the Blender addon into local Blender user config
    "$SSD_ROOT/envs/gamedev-mcp/bin/mcp-for-blender" install-addon || \
      "$SSD_ROOT/envs/gamedev-mcp/bin/python" -m blender_mcp install-addon || \
      echo "      [INFO] Run '$SSD_ROOT/envs/gamedev-mcp/bin/mcp-for-blender install-addon' after first Blender launch."

    # Helper script: auto-enables MCP for Blender addon + starts socket server on 127.0.0.1:9876
    cat << 'PYEOF' > "$SSD_ROOT/scripts/enable_blender_mcp.py"
import addon_utils
import bpy

for mod_name in ("mcp_for_blender", "blender_mcp", "addon"):
    try:
        addon_utils.enable(mod_name, default_set=True, persistent=True)
    except Exception:
        pass

try:
    bpy.ops.wm.save_userpref()
except Exception:
    pass

for op_path in (("blendermcp", "start_server"), ("mcp_for_blender", "start_server")):
    try:
        ns = getattr(bpy.ops, op_path[0], None)
        if ns and hasattr(ns, op_path[1]):
            getattr(ns, op_path[1])()
            print(f"[OK] Started Blender MCP server via bpy.ops.{op_path[0]}.{op_path[1]}()")
            break
    except Exception as exc:
        print(f"[INFO] Blender MCP auto-start hook ({op_path}): {exc}")
PYEOF

    cat << EOF > "$SSD_ROOT/scripts/launch-blender-mcp.sh"
#!/usr/bin/env bash
set -euo pipefail
# Launches Blender 5.2 LTS with the MCP for Blender server enabled on 127.0.0.1:9876
# Optional: pass a .blend file as \$1
BLENDER_BIN="$BLENDER_DIR/blender"
[[ -x "\$BLENDER_BIN" ]] || BLENDER_BIN="\$(command -v blender)"
exec "\$BLENDER_BIN" "\$@" --python "$SSD_ROOT/scripts/enable_blender_mcp.py"
EOF
    chmod +x "$SSD_ROOT/scripts/launch-blender-mcp.sh"
  else
    echo "    [Stage 22A] Skipped (STAGE_22A_BLENDER_AND_MCP=0)"
  fi

  # --- 22B. Unreal Engine 5 (Linux Vulkan/ROCm Runtime + Extraction + Dual MCP Connectors) ---
  if [[ "$STAGE_22B_UE5_AND_MCP" -eq 1 ]]; then
    echo "    [Stage 22B] Setting up Unreal Engine 5 Linux dependencies, extraction & MCP connectors..."

    # Ensure Vulkan / X11 / Wayland / Audio runtime libraries required by UnrealEditor on Ubuntu
    for ue_pkg in libvulkan1 mesa-vulkan-drivers vulkan-tools xdg-utils libnss3 libx11-xcb1 libxcb-xinerama0 libxkbcommon-x11-0 libglu1-mesa; do
      if ! dpkg -s "$ue_pkg" >/dev/null 2>&1; then
        sudo apt-get install -y "$ue_pkg" 2>/dev/null || echo "      [INFO] Optional UE5 pkg skipped: $ue_pkg"
      fi
    done

    # Locate Epic's official Linux Unreal Engine 5 binary zip (downloaded via free Epic account from unrealengine.com/linux)
    DETECTED_UE_ZIP="$UE5_ZIP_PATH"
    if [[ -z "$DETECTED_UE_ZIP" ]]; then
      DETECTED_UE_ZIP="$(ls -1 "$CACHE_ROOT/installers/"*Unreal_Engine*.zip "$HOME/Downloads/"*Unreal_Engine*.zip 2>/dev/null | sort -V | tail -n 1 || true)"
    fi

    if [[ -x "$UE5_DIR/Engine/Binaries/Linux/UnrealEditor" ]]; then
      echo "      [OK] Unreal Engine 5 already installed at $UE5_DIR"
    elif [[ -n "$DETECTED_UE_ZIP" && -f "$DETECTED_UE_ZIP" ]]; then
      echo "      Extracting Unreal Engine 5 archive ($DETECTED_UE_ZIP) -> $UE5_DIR ..."
      unzip -q -o "$DETECTED_UE_ZIP" -d "$UE5_DIR"
      # Handle nested top-level folder if present
      if [[ ! -x "$UE5_DIR/Engine/Binaries/Linux/UnrealEditor" ]]; then
        NESTED_UE="$(find "$UE5_DIR" -maxdepth 3 -path '*/Engine/Binaries/Linux/UnrealEditor' 2>/dev/null | head -n 1 || true)"
        if [[ -n "$NESTED_UE" ]]; then
          UE_ACTUAL_ROOT="$(dirname "$(dirname "$(dirname "$(dirname "$NESTED_UE")")")")"
          ln -sfn "$UE_ACTUAL_ROOT/Engine/Binaries/Linux/UnrealEditor" "$TOOLCHAINS_ROOT/bin/UnrealEditor"
        fi
      else
        ln -sfn "$UE5_DIR/Engine/Binaries/Linux/UnrealEditor" "$TOOLCHAINS_ROOT/bin/UnrealEditor"
      fi
      echo "      [OK] Unreal Engine 5 extracted and linked -> $TOOLCHAINS_ROOT/bin/UnrealEditor"
    else
      echo "      [INFO] Epic Games requires an authenticated browser login to download the Linux UE 5.9 binary zip."
      echo "             1. Download 'Linux_Unreal_Engine_5.9.*.zip' from: https://www.unrealengine.com/en-US/linux"
      echo "             2. Save it to: $CACHE_ROOT/installers/ (or pass UE5_ZIP_PATH=/path/to/zip)"
      echo "             3. Re-run Stage 22B (STAGE_22B_UE5_AND_MCP=1) to unpack & link it automatically."
    fi

    # Clone open-source `ChiR24/Unreal_mcp` (`EngineWire`) offline as a companion/fallback for UE 5.0-5.7+
    cd "$SSD_ROOT/agents/repos"
    if [[ ! -d Unreal_mcp ]]; then
      git clone --depth 1 https://github.com/ChiR24/Unreal_mcp.git || true
    fi
    if [[ -d "$SSD_ROOT/agents/repos/Unreal_mcp" && -f "$SSD_ROOT/agents/repos/Unreal_mcp/package.json" ]]; then
      echo "      Building EngineWire (ChiR24/Unreal_mcp) Node MCP server offline..."
      (
        cd "$SSD_ROOT/agents/repos/Unreal_mcp"
        pnpm install --store-dir "$PNPM_STORE_DIR" || npm install || true
        pnpm run build || npm run build || true
      )
    fi

    # Helper script to launch Unreal Editor on AMD R9700 Vulkan with native Unreal MCP enabled
    cat << EOF > "$SSD_ROOT/scripts/launch-ue5-mcp.sh"
#!/usr/bin/env bash
set -euo pipefail
# Launches Unreal Engine 5 Editor with Vulkan on AMD R9700 + native Unreal MCP server
UE_BIN="$TOOLCHAINS_ROOT/bin/UnrealEditor"
[[ -x "\$UE_BIN" ]] || UE_BIN="$UE5_DIR/Engine/Binaries/Linux/UnrealEditor"
if [[ ! -x "\$UE_BIN" ]]; then
  echo "!!! UnrealEditor binary not found. Download Linux_Unreal_Engine_5.9.*.zip from https://www.unrealengine.com/en-US/linux"
  echo "    into $CACHE_ROOT/installers/ and re-run Stage 22B."
  exit 1
fi
exec "\$UE_BIN" "\$@" -vulkan
EOF
    chmod +x "$SSD_ROOT/scripts/launch-ue5-mcp.sh"
  else
    echo "    [Stage 22B] Skipped (STAGE_22B_UE5_AND_MCP=0)"
  fi

  # --- 22C. GameDev Workspace + Kilo Code / VS Code MCP Configs + `game-architect` Mode ---
  if [[ "$STAGE_22C_GAMEDEV_WORKSPACE" -eq 1 ]]; then
    echo "    [Stage 22C] Configuring $GAMEDEV_ROOT with Blender + UE5 MCPs & game-architect mode..."
    mkdir -p "$GAMEDEV_ROOT/.kilo" "$GAMEDEV_ROOT/.kilocode" "$GAMEDEV_ROOT/.vscode"

    # Kilo Code workspace config (.kilo/kilo.jsonc) — connects NemoChonk 95B to Blender + native UE 5.9 MCP
    cat << EOF > "$GAMEDEV_ROOT/.kilo/kilo.jsonc"
{
  "mcp": {
    "blender": {
      "type": "local",
      "command": ["$SSD_ROOT/envs/gamedev-mcp/bin/mcp-for-blender"],
      "environment": {
        "BLENDER_HOST": "127.0.0.1",
        "BLENDER_PORT": "9876"
      },
      "enabled": true,
      "timeout": 60000
    },
    "unreal-mcp-native": {
      "type": "remote",
      "url": "$UE5_MCP_URL",
      "enabled": true,
      "timeout": 60000
    }
  }
}
EOF

    # Legacy .kilocode/mcp.json & VS Code .vscode/mcp.json
    cat << EOF > "$GAMEDEV_ROOT/.kilocode/mcp.json"
{
  "mcpServers": {
    "blender": {
      "command": "$SSD_ROOT/envs/gamedev-mcp/bin/mcp-for-blender",
      "args": [],
      "env": {
        "BLENDER_HOST": "127.0.0.1",
        "BLENDER_PORT": "9876"
      }
    },
    "unreal-mcp-native": {
      "url": "$UE5_MCP_URL"
    }
  }
}
EOF

    cat << EOF > "$GAMEDEV_ROOT/.vscode/mcp.json"
{
  "servers": {
    "blender": {
      "type": "stdio",
      "command": "$SSD_ROOT/envs/gamedev-mcp/bin/mcp-for-blender",
      "args": [],
      "env": {
        "BLENDER_HOST": "127.0.0.1",
        "BLENDER_PORT": "9876"
      }
    },
    "unreal-mcp-native": {
      "type": "http",
      "url": "$UE5_MCP_URL"
    }
  }
}
EOF

    # Game-Architect custom mode for Kilo Code (tuned for NemoChonk 95B Profile A & B Vision)
    cat << 'EOF' > "$GAMEDEV_ROOT/.kilocodemodes"
{
  "customModes": [
    {
      "slug": "game-architect",
      "name": "3D & Game Architect (UE5 + Blender)",
      "roleDefinition": "You are a senior Technical Artist and Unreal Engine 5 / Blender 5.2 LTS Game Architect operating 100% offline with NemoChonk 95B. Workflow: (1) Use the `blender` MCP server to procedurally model, sculpt, UV-unwrap, rig, apply PBR materials/Geometry Nodes, and export clean glTF/FBX/USD assets into `/srv/lab/gamedev-workspace/exports/`. (2) Use `unreal-mcp-native` (UE 5.9 built-in Unreal MCP) to import assets, assemble levels, author Blueprints, configure Lumen/Nanite/Niagara/MetaSounds/UMG UI, and run Play-In-Editor tests. (3) When running NemoChonk Profile B (`mmproj-BF16` vision), capture and inspect Blender & UE5 viewport screenshots to iteratively refine lighting, framing, scale, and geometry. (4) Keep all assets and libraries strictly local (Objaverse `.glb`, Thingi10K, Google Scanned Objects on `/mnt/lab-hdd/lab-data/datasets/`) with zero external CDN calls.",
      "groups": ["read", "edit", "command", "mcp"]
    }
  ]
}
EOF

    cat << EOF > "$GAMEDEV_ROOT/AGENTS.md"
# Off-Grid 3D & Game Creation Workspace (Unreal Engine 5 + Blender 5.2 LTS)
- Open this folder (\`$GAMEDEV_ROOT\`) in VS Code / Kilo Code and select the **game-architect** mode with **NemoChonk 95B** (Profile A for fast scripting, or Profile B with \`mmproj-BF16\` vision to inspect viewport screenshots).
- **Start Blender MCP:** Run \`$SSD_ROOT/scripts/launch-blender-mcp.sh\` (listens on \`127.0.0.1:9876\`).
- **Start Unreal Engine 5.9 MCP:** Run \`$SSD_ROOT/scripts/launch-ue5-mcp.sh\`, open your \`.uproject\`, enable **Plugins -> Unreal MCP -> All Toolsets**, and verify **Editor Preferences -> Agentic Workflows -> Model Context Protocol -> Auto Start Server** (default \`$UE5_MCP_URL\`).
- **Local 3D Asset Libraries (Zero Internet):**
  - Objaverse \`.glb\` shards: \`$DATASETS_DIR/11_repro_labs/05_3d_geometry/objaverse\`
  - Thingi10K \`.stl\` meshes: \`$DATASETS_DIR/12_vision_3d_geom_graphs/02_3d_meshes_cad_scenes/Thingi10K\`
  - Google Scanned Objects \`.glb\`: \`$DATASETS_DIR/12_vision_3d_geom_graphs/02_3d_meshes_cad_scenes/google-scanned-objects\`
EOF

    # Helper script to spawn a new offline Blender + UE5 game project wired to Kilo Code
    cat << EOF > "$SSD_ROOT/scripts/new-offline-gamedev-project.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_game_project}"
ABS_PROJ="\$(readlink -f "\$PROJ_DIR")"
mkdir -p "\$ABS_PROJ"/{blender,ue5,exports,.kilo,.kilocode,.vscode}
cp "$GAMEDEV_ROOT/.kilo/kilo.jsonc" "\$ABS_PROJ/.kilo/kilo.jsonc"
cp "$GAMEDEV_ROOT/.kilocode/mcp.json" "\$ABS_PROJ/.kilocode/mcp.json"
cp "$GAMEDEV_ROOT/.vscode/mcp.json" "\$ABS_PROJ/.vscode/mcp.json"
cp "$GAMEDEV_ROOT/.kilocodemodes" "\$ABS_PROJ/.kilocodemodes"
cp "$GAMEDEV_ROOT/AGENTS.md" "\$ABS_PROJ/AGENTS.md"
echo ">>> Created offline GameDev project (UE5 + Blender + Kilo Code MCPs) at \$ABS_PROJ"
EOF
    chmod +x "$SSD_ROOT/scripts/new-offline-gamedev-project.sh"
  else
    echo "    [Stage 22C] Skipped (STAGE_22C_GAMEDEV_WORKSPACE=0)"
  fi
fi

# ==============================================================================
# STAGE 23: ICLR/NEURIPS ML RESEARCHER PEDAGOGICAL TRACK & REPRODUCIBILITY HARNESS
#   Closes the remaining gap for publication-grade offline ML/DL experimentation:
#     23A. Installs missing ICLR/NeurIPS methodology packages into BOTH `lab-rocm-torch`
#          and `ml-core` (+ caches wheels to HDD): hydra-core, omegaconf, tyro, pydantic,
#          rliable, torchinfo, fvcore, calflops, SciencePlots, pingouin, pyinstrument, tabulate
#     23B. Caches official ICLR 2026 (`ICLR/Master-Template`) & NeurIPS 2026 LaTeX
#          author kits offline into `$CURRICULUM_ROOT/templates/`
#     23C. Writes the reusable ICLR/NeurIPS Repro Harness (`repro_utils.py`,
#          `compute_audit.py`, `stats_eval.py`, `REPRO_CHECKLIST.md`), 6 progressive
#          reproduction lab briefs (`01`..`06`), and `/srv/lab/scripts/new-repro-lab.sh`
# ==============================================================================
if [[ "$STAGE_RESEARCH_CURRICULUM" -eq 1 ]]; then
  echo ">>> [Stage 23/23] Installing ICLR/NeurIPS reproducibility packages, LaTeX templates & 6-lab curriculum..."

  # --- 23A. Missing Experiment-Config, Matched-FLOPs, Profiling & Statistical Rigor Packages ---
  if [[ "$STAGE_23A_REPRO_PACKAGES" -eq 1 ]]; then
    echo "    [Stage 23A] Installing hydra-core, tyro, rliable, torchinfo, fvcore, calflops, SciencePlots, pingouin, pyinstrument..."
    REPRO_PKGS=(
      hydra-core
      omegaconf
      tyro
      pydantic
      rliable
      torchinfo
      fvcore
      calflops
      SciencePlots
      pingouin
      pyinstrument
      tabulate
    )
    if [[ -x "$ANACONDA_DIR/bin/conda" ]] && "$ANACONDA_DIR/bin/conda" env list | grep -q "^lab-rocm-torch "; then
      load_conda
      conda run -n lab-rocm-torch pip install --cache-dir "$PIP_CACHE_DIR" "${REPRO_PKGS[@]}" || true
    fi
    if [[ -d "$SSD_ROOT/envs/ml-core" ]]; then
      uv pip install --python "$SSD_ROOT/envs/ml-core/bin/python" "${REPRO_PKGS[@]}" || true
      "$SSD_ROOT/envs/ml-core/bin/pip" download -d "$CACHE_ROOT/wheels" "${REPRO_PKGS[@]}" || true
    fi
  else
    echo "    [Stage 23A] Skipped (STAGE_23A_REPRO_PACKAGES=0)"
  fi

  # --- 23B. Official ICLR 2026 & NeurIPS 2026 LaTeX Author Kits (Cached Offline) ---
  if [[ "$STAGE_23B_PAPER_TEMPLATES" -eq 1 ]]; then
    echo "    [Stage 23B] Caching official ICLR 2026 & NeurIPS 2026 LaTeX templates -> $CURRICULUM_ROOT/templates..."
    cd "$CURRICULUM_ROOT/templates"

    # Official ICLR Master-Template (includes iclr2026/iclr2026_conference.sty, .bst, math_commands.tex)
    [[ -d ICLR-Master-Template ]] || git clone --depth 1 https://github.com/ICLR/Master-Template.git ICLR-Master-Template || true

    # Dynamically locate & download official NeurIPS 2026 LaTeX style kit from neurips.cc CallForPapers
    mkdir -p neurips_2026
    if [[ ! -f "$CURRICULUM_ROOT/templates/neurips_2026/neurips_2026.sty" ]]; then
      NEURIPS_ZIP_URL="$(curl -fsSL --connect-timeout 15 "https://neurips.cc/Conferences/2026/CallForPapers" 2>/dev/null \
        | grep -oE 'https://[^"]+NeurIPS[^"]*2026[^"]*\.zip|https://media\.neurips\.cc/[^"]+\.zip' \
        | head -n 1 || true)"
      if [[ -n "$NEURIPS_ZIP_URL" ]]; then
        echo "      Downloading official NeurIPS 2026 LaTeX kit: $NEURIPS_ZIP_URL"
        curl -fsSL "$NEURIPS_ZIP_URL" -o "$CURRICULUM_ROOT/templates/neurips_2026.zip" && \
          unzip -q -o "$CURRICULUM_ROOT/templates/neurips_2026.zip" -d "$CURRICULUM_ROOT/templates/neurips_2026" || true
      else
        echo "      [INFO] Could not auto-scrape NeurIPS 2026 zip URL; check https://neurips.cc/Conferences/2026/CallForPapers if needed."
      fi
    fi
  else
    echo "    [Stage 23B] Skipped (STAGE_23B_PAPER_TEMPLATES=0)"
  fi

  # --- 23C. Reusable ICLR/NeurIPS Repro Harness, 6 Lab Briefs & Scaffolder ---
  if [[ "$STAGE_23C_CURRICULUM_LABS" -eq 1 ]]; then
    echo "    [Stage 23C] Writing ICLR/NeurIPS reproducibility harness & 6-lab curriculum -> $CURRICULUM_ROOT..."
    TPL="$CURRICULUM_ROOT/repro_template"
    mkdir -p "$TPL"/{configs,src,eval,paper} "$CURRICULUM_ROOT/labs"

    cat << 'PYEOF' > "$TPL/src/repro_utils.py"
"""
ICLR / NeurIPS Standard Reproducibility & MLflow Logging Utilities (ROCm / Dual R9700).
- Seeds Python, NumPy, and PyTorch deterministically.
- Captures exact git commit, ROCm/PyTorch versions, GPU hardware, and Hydra config.
- Logs every run (including failed runs!) to local SQLite MLflow with HDD artifacts.
"""
import os
import platform
import random
import subprocess
from pathlib import Path
from typing import Any

import mlflow
import numpy as np
import torch


def seed_everything(seed: int, deterministic: bool = True) -> None:
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)
    if torch.cuda.is_available():
        torch.cuda.manual_seed_all(seed)
    if deterministic:
        torch.backends.cudnn.deterministic = True
        torch.backends.cudnn.benchmark = False
        try:
            torch.use_deterministic_algorithms(True, warn_only=True)
        except Exception:
            pass


def get_system_fingerprint() -> dict[str, Any]:
    git_sha = "uncommitted"
    try:
        git_sha = subprocess.check_output(
            ["git", "rev-parse", "--short", "HEAD"], stderr=subprocess.DEVNULL, text=True
        ).strip()
    except Exception:
        pass
    gpus = []
    if torch.cuda.is_available():
        for i in range(torch.cuda.device_count()):
            gpus.append(torch.cuda.get_device_name(i))
    return {
        "git_sha": git_sha,
        "python": platform.python_version(),
        "torch": torch.__version__,
        "hip_version": getattr(torch.version, "hip", None) or "cpu",
        "gpu_count": len(gpus),
        "gpus": ", ".join(gpus) if gpus else "cpu",
        "host": platform.node(),
    }


def start_mlflow_run(experiment_name: str, run_name: str, params: dict[str, Any]):
    tracking_uri = os.environ.get(
        "MLFLOW_TRACKING_URI",
        f"sqlite:////{os.environ.get('SSD_ROOT', '/srv/lab')}/workspace/mlflow.db",
    )
    mlflow.set_tracking_uri(tracking_uri)
    mlflow.set_experiment(experiment_name)
    run = mlflow.start_run(run_name=run_name)
    mlflow.set_tags(get_system_fingerprint())
    flat_params = {k: str(v)[:250] for k, v in params.items()}
    mlflow.log_params(flat_params)
    return run
PYEOF

    cat << 'PYEOF' > "$TPL/src/compute_audit.py"
"""
Matched-FLOPs, Parameter Count & ROCm Profiler Audit Utility.
Verifies that architectural comparisons (e.g., Transformer vs. Mamba/SSM/GNN) are
strictly FLOPs- and parameter-matched before running multi-seed training.
"""
from pathlib import Path
from typing import Any

import torch


def audit_model_compute(
    model: torch.nn.Module,
    input_shape: tuple[int, ...],
    dtype: torch.dtype = torch.float32,
    input_dtype: torch.dtype | None = None,
    device: str | None = None,
) -> dict[str, Any]:
    dev = device or ("cuda" if torch.cuda.is_available() else "cpu")
    model = model.to(dev)
    total_params = sum(p.numel() for p in model.parameters())
    trainable_params = sum(p.numel() for p in model.parameters() if p.requires_grad)

    in_dt = input_dtype or dtype
    if in_dt in (torch.int32, torch.int64, torch.long):
        dummy = torch.randint(0, 100, input_shape, dtype=in_dt, device=dev)
    else:
        dummy = torch.randn(input_shape, dtype=in_dt, device=dev)

    flops = None
    try:
        from fvcore.nn import FlopCountAnalysis

        flops = int(FlopCountAnalysis(model, (dummy,)).total())
    except Exception:
        try:
            from calflops import calculate_flops

            f_val, _, _ = calculate_flops(
                model=model,
                input_shape=input_shape,
                output_as_string=False,
                print_results=False,
                print_detailed=False,
            )
            flops = int(f_val)
        except Exception:
            flops = None

    return {
        "device": dev,
        "total_params": total_params,
        "trainable_params": trainable_params,
        "forward_flops": flops,
        "input_shape": list(input_shape),
    }


def profile_rocm_step(
    step_fn,
    out_trace_path: str | Path,
    warmup: int = 3,
    active: int = 5,
) -> Path:
    """Record a Chrome/Perfetto-compatible PyTorch ROCm GPU+CPU trace."""
    out_path = Path(out_trace_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    activities = [torch.profiler.ProfilerActivity.CPU]
    if torch.cuda.is_available():
        activities.append(torch.profiler.ProfilerActivity.CUDA)
    with torch.profiler.profile(
        activities=activities,
        schedule=torch.profiler.schedule(wait=1, warmup=warmup, active=active, repeat=1),
        record_shapes=True,
        profile_memory=True,
        with_flops=True,
    ) as prof:
        for _ in range(1 + warmup + active):
            step_fn()
            if torch.cuda.is_available():
                torch.cuda.synchronize()
            prof.step()
    prof.export_chrome_trace(str(out_path))
    return out_path
PYEOF

    cat << 'PYEOF' > "$TPL/src/stats_eval.py"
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
PYEOF

    cat << 'EOF' > "$TPL/REPRO_CHECKLIST.md"
# ICLR / NeurIPS Reproduction & Audit Checklist

Before marking a lab reproduction **Verified**, **Falsified**, or **Inconclusive**, confirm every item:

1. **Claim Extraction:** Quote the exact Table/Figure number, metric, dataset split, and baseline from the local PDF/LaTeX (`local-research-library` MCP).
2. **Environment & Hardware Lock:** Record `git rev-parse HEAD`, Python/PyTorch/ROCm versions, GPU count (`1x` or `2x R9700`), and exact Hydra YAML config in MLflow.
3. **Immutable Evaluation:** Place dataset splits and metric evaluators inside `eval/` and NEVER modify them while tuning models.
4. **Matched-Compute Audit:** Run `src/compute_audit.py` on both your method and the baseline (verify parameter count, forward FLOPs, and wall-clock step time on `gfx1201`).
5. **Multi-Seed Statistical Rigor:** Run at least 3–5 seeds (or report exact compute budget if scaled down). Report Mean ± Std, IQM, and 95% stratified bootstrap CIs via `src/stats_eval.py`.
6. **Failure Logs & Honest Scale Disclosure:** Keep failed runs in MLflow (do not delete them) and explicitly disclose any batch-size, step-count, or dataset-scale differences from the paper.
7. **Adversarial Audit Pass:** Switch Kilo Code to `adversarial-reviewer` mode to audit train/val leakage, silent broadcasting bugs, seed cherry-picking, and unfair baseline hyperparameters.
8. **Own-Words Takeaway & LaTeX Report:** Compile a 2–4 page report in `paper/` using the offline ICLR 2026 or NeurIPS 2026 template, writing the final takeaway in your own words.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/README.md"
# Off-Grid ML/DL Researcher Mastery Track (ICLR / NeurIPS Standard)

Six progressive, hands-on reproduction labs designed specifically for your dual-R9700 workstation,
offline research library, datasets on `/mnt/lab-hdd`, and Kilo Code + NemoChonk 95B multi-mode workflow.

| Lab | Theme & ICLR/NeurIPS Pillar | Local Datasets & Repos | Primary Kilo Code Modes |
| :--- | :--- | :--- | :--- |
| **Lab 01** | **Tool Mastery & Mechanistic Sequence Probing** (MQAR / MAD: Attention vs. Mamba/SSM) | `11_repro_labs/01_arch_probing/{zoology,mad-lab}` | `theorist` -> `lab-runner` -> `adversarial-reviewer` |
| **Lab 02** | **Matched-FLOPs Pretraining & Custom ROCm/Triton Kernel** (nanoGPT vs. Mamba/GLA on FineWeb-Edu) | `01_proto/{TinyStories,fineweb-edu-10BT}`, `agents/repos/nanoGPT` | `kernel-smith` -> `lab-runner` -> `adversarial-reviewer` |
| **Lab 03** | **LRM Post-Training & RLVR Reproduction** (s1 / LIMO / GRPO / DAPO test-time scaling) | `04b_lrm_rlvr/{s1K,LIMO,DAPO-Math-17k,Big-Math-RL-Verified}`, `library/repos/{s1,LIMO,open-r1,verl}` | `theorist` -> `lab-runner` -> `adversarial-reviewer` |
| **Lab 04** | **Geometric, Graph & 3D Deep Learning** (Beyond-1-WL GNNs on BREC/LRGB + 3D Mesh Geometry on Thingi10K/Objaverse) | `11_repro_labs/03_algo_graphs/LRGB`, `12_vision_3d_geom_graphs/{04_graph_structures/BREC,02_3d_meshes_cad_scenes/Thingi10K}` | `theorist` -> `lab-runner` (Three.js 3D viz) |
| **Lab 05** | **Scientific ML & Physics PDE / Offline World Models** (Neural Operators on The Well OR OGBench 1M) | `08_science_graphs/the_well`, `11_repro_labs/04_rl_world_models/ogbench_data` | `theorist` -> `kernel-smith` -> `lab-runner` |
| **Lab 06** | **Full End-to-End ICLR/NeurIPS Paper Reproduction + Adversarial Falsification + Formal Lemma** | Any paper from `search_conferences` (ICLR/NeurIPS 2022–2026) + `Lean 4` master workspace | All 5 modes (`theorist`, `kernel-smith`, `lab-runner`, `adversarial-reviewer`, `lean-prover`) |

## Quickstart
Spawn any lab into `/srv/lab/workspace/` with full MCP, MLflow, statistical eval, and LaTeX report scaffolding:
```bash
/srv/lab/scripts/new-repro-lab.sh lab01_sequence_probing /srv/lab/workspace/lab01_sequence_probing
```
EOF

    # Write the 6 detailed Lab Briefs
    cat << 'EOF' > "$CURRICULUM_ROOT/labs/01_sequence_probing_mad_zoology.md"
# Lab 01 — Off-Grid Stack Mastery & Sequence Architecture Probing (MAD / Zoology)
- **Target Duration:** 2–3 days (fast iterations, minutes per run on 1x R9700).
- **Local References:** Call `search_papers("Mamba structured state space duality")` and `search_conferences("Zoology recall associative memory")`. Repos: `/srv/lab/datasets/11_repro_labs/01_arch_probing/{zoology,mad-lab}`.
- **Goal:** Reproduce the Multi-Query Associative Recall (MQAR) scaling gap between standard causal Attention, Hyena/Conv, and State-Space Models across sequence lengths 64 -> 512 and state dimensions 64 -> 256.
- **System Skills Mastered:**
  1. Launch `start-local-services.sh`, `start-nemochonk-profile-A-vram.sh high`, and `watch-agent-live.sh`.
  2. Query `local-research-library`, `duckdb-datasets`, `mlflow`, and `serena` MCP servers from Kilo Code.
  3. Enforce `eval/` immutability, run 5 seeds per configuration, verify matched parameters/FLOPs with `src/compute_audit.py`, and generate a 95% bootstrap CI table + figure with `src/stats_eval.py`.
  4. Run `adversarial-reviewer` mode to audit for train/val leakage and report Verdict (Verified / Falsified / Inconclusive).
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/02_matched_flops_pretraining_rocm.md"
# Lab 02 — Matched-FLOPs Language Modeling & ROCm/Triton Kernel Profiling
- **Target Duration:** 4–6 days (uses Mode B split-GPU overnight training or 2x R9700 DDP).
- **Local References:** `search_papers("Chinchilla scaling laws")`, `search_papers("FlashAttention-2")`, `search_papers("Mamba-2")`. Dataset: `/srv/lab/datasets/01_proto/TinyStories` (stage to `/srv/lab/scratch-ssd` via `stage-dataset-to-ssd.sh`), then `01_proto/fineweb-edu-10BT`. Codebase: `/srv/lab/agents/repos/nanoGPT` & `/srv/lab/library/repos/mamba`.
- **Goal:** Train two strictly FLOPs-matched ~50M–125M models (Transformer w/ RoPE+RMSNorm+SwiGLU vs. architectural modification of your choice: e.g., GQA, MLA, or SSM hybrid) on the same token budget.
- **System Skills Mastered:**
  1. Stage hot shards HDD -> SSD scratch and stream Parquet cleanly without CPU bottlenecks (`pyinstrument`).
  2. Profile GPU utilization on `gfx1201` with `src/compute_audit.py` (`profile_rocm_step`) and inspect bottlenecks.
  3. Use Kilo Code `kernel-smith` mode to implement and numerically verify (`fp64` reference test) one fused Triton or C++/HIP/nanobind operator (e.g., fused RMSNorm or RoPE).
  4. Log checkpoints to `/mnt/lab-hdd/lab-data/archives/checkpoints/` and compare validation perplexity vs. FLOPs & wall-clock time in MLflow.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/03_lrm_rlvr_post_training.md"
# Lab 03 — Large Reasoning Models (LRMs): s1/LIMO SFT & GRPO/DAPO RLVR
- **Target Duration:** 5–7 days.
- **Local References:** `search_papers("s1 simple test-time scaling")`, `search_papers("LIMO less is more")`, `search_papers("DAPO open-source RL")`, `search_papers("DeepSeek-R1")`. Repos: `/srv/lab/library/repos/{s1,LIMO,Logic-RL,open-r1,verl}`. Datasets: `/srv/lab/datasets/04b_lrm_rlvr/{s1K,LIMO,DAPO-Math-17k,Big-Math-RL-Verified}` + `11_repro_labs/02_formal_reasoning/{GSM-Symbolic,ZebraLogicBench,MathArena-aime_2026}`.
- **Goal:** Reproduce the test-time budget forcing curve (s1) or rule-based GRPO/DAPO reward dynamics on a small open base model, comparing pass@1 and pass@k on GSM-Symbolic (testing reasoning robustness under surface perturbations) vs. standard math benchmarks.
- **System Skills Mastered:**
  1. Conda `lab-lrm-rl` environment (`math-verify`, `trl`, `ray`, `peft`).
  2. Deterministic symbolic reward verification (no LLM-as-judge drift).
  3. Analyzing reward hacking, response-length collapse, and entropy trends in MLflow.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/04_geometric_graph_3d_learning.md"
# Lab 04 — Combinatorial Graphs (Beyond 1-WL) & 3D Geometric Deep Learning
- **Target Duration:** 5–7 days.
- **Local References:** `search_conferences("graph expressivity 1-WL BREC")` & `search_arxiv_domains("discrete differential geometry mesh neural", category="math.DG")`. Datasets: `/srv/lab/datasets/12_vision_3d_geom_graphs/04_graph_structures/{BREC,graphs-datasets/CSL,graphs-datasets/ZINC}`, `11_repro_labs/03_algo_graphs/LRGB`, `12_vision_3d_geom_graphs/02_3d_meshes_cad_scenes/Thingi10K`, `03_combinatorial_geometry/polytopes-4d`.
- **Goal:**
  - **Track A (Graphs):** Reproduce the expressivity ceiling of MPNN/GIN vs. subgraph/spectral/higher-order GNNs on `CSL` and `BREC` (400 non-isomorphic pairs), plus long-range propagation on `LRGB` (`Peptides-func`).
  - **Track B (3D/Combinatorial Geometry):** Compute topological & differential invariants (`GUDHI` persistence diagrams, `libigl`/`geometry-central` discrete curvature) on `Thingi10K` or `polytopes-4d` (via DuckDB + `CYTools`), train a geometric classifier/regressor, and visualize predictions interactively using `new-offline-threejs-lab.sh`.
- **System Skills Mastered:** Cross-language C++/Python (`nanobind` + `libigl`/`CGAL`), DuckDB querying over 474M Parquet rows, and interactive 3D Three.js visualization.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/05_physics_pde_and_world_models.md"
# Lab 05 — Scientific ML (The Well PDEs) & Offline Goal-Conditioned RL (OGBench)
- **Target Duration:** 5–7 days.
- **Local References:** `search_conferences("The Well physics benchmark")` & `search_conferences("OGBench offline goal-conditioned RL")`. Datasets: `/srv/lab/datasets/08_science_graphs/the_well/{gray_scott_reaction_diffusion,turbulent_radiative_layer_2D,shear_flow}` and `11_repro_labs/04_rl_world_models/ogbench_data`.
- **Goal:**
  - **Option A (Physics PDEs):** Reproduce FNO vs. U-Net/Transformer rollout stability on `gray_scott_reaction_diffusion` or `shear_flow` (leak-free v2.0), measuring VRMSE across rollout horizons and energy/spectral conservation. Inspect raw HDF5 tensors in VS Code with `H5Web`.
  - **Option B (Offline RL / World Models):** Reproduce IQL / HIQL / CRL baselines on 3 `OGBench` tasks (`pointmaze-medium`, `antmaze-medium`, `cube-single`) across 5 seeds and report IQM + 95% stratified bootstrap CIs via `rliable`.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/06_full_iclr_neurips_paper_repro_and_lean.md"
# Lab 06 — Capstone: End-to-End ICLR/NeurIPS Reproduction, Audit & Formal Verification
- **Target Duration:** 1–2 weeks.
- **Local References:** Pick ANY 2024–2026 ICLR or NeurIPS paper from your offline archive (`search_conferences`) that includes a cloned local GitHub repo (`local_repos`) and uses one of your offline datasets.
- **Goal:** Execute a complete, conference-grade scientific reproduction & extension:
  1. **Literature & Theory (`theorist` mode):** Read the paper PDF (`read_paper_pdf`) and OpenReview rebuttals; formalize and verify ONE core mathematical lemma or inequality from the paper in Lean 4 (`lean-prover` mode + `lean-lsp-mcp` + `search_lean_vault`).
  2. **Clean Re-Implementation (`lab-runner` + `kernel-smith`):** Reproduce the paper's main Table/Figure from its local repo (and/or clean re-implementation) across multiple seeds, logging every run to MLflow.
  3. **Stress-Test & Falsification (`adversarial-reviewer` mode):** Test one stress condition or ablation the authors omitted (e.g., matched-FLOPs baseline, OOD shift, hyperparameter sensitivity, or bug check).
  4. **Publication-Grade Artifact:** Compile a 4–8 page paper using your offline ICLR 2026 or NeurIPS 2026 LaTeX template (`$CURRICULUM_ROOT/templates/`), complete with `REPRO_CHECKLIST.md`, Claim-vs-Reproduced table, and honest Verdict.
EOF

    # Helper script to spawn a new ICLR/NeurIPS-grade reproduction lab wired to Kilo Code + MLflow + LaTeX
    cat << EOF > "$SSD_ROOT/scripts/new-repro-lab.sh"
#!/usr/bin/env bash
set -euo pipefail
LAB_NAME="\${1:?Usage: \$0 <lab_name> [/path/to/dest_dir]}"
DEST_DIR="\${2:-$SSD_ROOT/workspace/\$LAB_NAME}"
mkdir -p "\$DEST_DIR"
ABS_DEST="\$(readlink -f "\$DEST_DIR")"

rsync -a "$TPL/" "\$ABS_DEST/"
if [[ -d "$CURRICULUM_ROOT/templates/ICLR-Master-Template/iclr2026" ]]; then
  mkdir -p "\$ABS_DEST/paper/iclr2026"
  cp -r "$CURRICULUM_ROOT/templates/ICLR-Master-Template/iclr2026/." "\$ABS_DEST/paper/iclr2026/"
fi
if [[ -d "$CURRICULUM_ROOT/templates/neurips_2026" ]] && ls "$CURRICULUM_ROOT/templates/neurips_2026/"* >/dev/null 2>&1; then
  mkdir -p "\$ABS_DEST/paper/neurips2026"
  cp -r "$CURRICULUM_ROOT/templates/neurips_2026/." "\$ABS_DEST/paper/neurips2026/"
fi

# Initialize git repo so repro_utils.py records exact commit SHAs in MLflow
if [[ ! -d "\$ABS_DEST/.git" ]]; then
  (cd "\$ABS_DEST" && git init -q && git add -A && git commit -q -m "Init ICLR/NeurIPS repro lab: \$LAB_NAME" || true)
fi

# Wire Kilo Code & VS Code offline MCP configs (Serena, MLflow, DuckDB, Research Library, Qdrant, Git)
if [[ -x "$SSD_ROOT/scripts/init-experiment-repo.sh" ]]; then
  "$SSD_ROOT/scripts/init-experiment-repo.sh" "\$ABS_DEST"
fi

echo ">>> Created ICLR/NeurIPS reproduction lab at \$ABS_DEST"
echo ">>> Curriculum briefs live in: $CURRICULUM_ROOT/labs/"
echo ">>> Open \$ABS_DEST in VS Code / Kilo Code and start with 'theorist' mode!"
EOF
    chmod +x "$SSD_ROOT/scripts/new-repro-lab.sh"

    # Unpack & deploy the COMPLETE 12-Lab Mastery Suite (6 ML/DL ICLR-NeurIPS Labs + 6 Exhaustive Lean 4 Infra & Theory-Design Labs)
    echo "    [Stage 23C] Extracting & deploying all 12 Mastery Labs (6 ML + 6 Lean 4) -> $CURRICULUM_ROOT/offgrid_mastery_labs..."
    base64 -d << 'MASTERY_12LABS_B64_EOF' | tar -xz -C "$CURRICULUM_ROOT"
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
bD6bz+bzb/8XUT3MrAD4BwA=
MASTERY_12LABS_B64_EOF
    SSD_ROOT="$SSD_ROOT" CURRICULUM_ROOT="$CURRICULUM_ROOT" WORKSPACE_ROOT="$SSD_ROOT/workspace" LEAN_ROOT="$LEAN_ROOT" \
      "$CURRICULUM_ROOT/offgrid_mastery_labs/deploy_to_offgrid_lab.sh"
    ln -sfn "$CURRICULUM_ROOT/offgrid_mastery_labs/deploy_to_offgrid_lab.sh" "$SSD_ROOT/scripts/deploy-mastery-labs.sh"
    ln -sfn "$CURRICULUM_ROOT/offgrid_mastery_labs/run_all_smoke_tests.sh" "$SSD_ROOT/scripts/verify-mastery-labs.sh"
  else
    echo "    [Stage 23C] Skipped (STAGE_23C_CURRICULUM_LABS=0)"
  fi
fi

# ==============================================================================
# STAGE 24: OPEN-ACCESS SCIENTIFIC BOOKS + PERSONAL BOOK DROP-IN VAULT & QDRANT RAG
#   Stored strictly on 12 TB HDD ($BOOKS_DIR -> /mnt/lab-hdd/lab-data/books; symlinked at /srv/lab/books):
#     - $BOOKS_OPEN_ACCESS_DIR : Curated legally open-access ML/DL/RL, Mathematics, Physics,
#                                Logic & Lean 4 textbooks + optional OAPEN/DOAB STEM OA harvest
#     - $BOOKS_PERSONAL_DIR    : Dedicated drop-in folder for YOUR OWN books (PDF, EPUB, MD, TXT, TEX)
#                                Drop any books here (or set PERSONAL_BOOKS_SRC=/path/to/books) and
#                                re-run Stage 24 (or /srv/lab/scripts/index-personal-books.sh offline!)
#   Indexed incrementally into Qdrant collection `scientific_books_library` (INT8 in RAM, BF16 GPU,
#   checkpointed per file in SQLite WAL) and exposed via `local-research-library` MCP (`search_books`,
#   `list_books`, `read_book_pages`).
# ==============================================================================
if [[ "$STAGE_SCIENTIFIC_BOOKS" -eq 1 ]]; then
  echo ">>> [Stage 24/24] Setting up Open-Access Scientific Books + Personal Book Vault -> 12 TB HDD ($BOOKS_DIR)..."
  load_conda
  mkdir -p \
    "$BOOKS_OPEN_ACCESS_DIR"/{01_ml_dl_rl,02_math_algebra_topology_analysis,03_physics_qft_quantum,04_logic_hott_lean4,05_oapen_doab_stem,06_mit_ocw} \
    "$BOOKS_PERSONAL_DIR"

  # Helper: idempotent resumable PDF downloader (skips valid files > 32 KB)
  fetch_oa_book() {
    local dest="$1"
    local url="$2"
    local fallback_url="${3:-}"
    if [[ -f "$dest" ]] && [[ "$(stat -c%s "$dest" 2>/dev/null || echo 0)" -gt 32768 ]]; then
      return 0
    fi
    mkdir -p "$(dirname "$dest")"
    echo "      Fetching OA book: $(basename "$dest")"
    if aria2c -c -x 4 -s 4 --max-tries=3 --retry-wait=3 --connect-timeout=20 -d "$(dirname "$dest")" -o "$(basename "$dest")" "$url" 2>/dev/null; then
      if [[ "$(stat -c%s "$dest" 2>/dev/null || echo 0)" -gt 32768 ]]; then
        return 0
      fi
    fi
    rm -f "$dest" "${dest}.aria2"
    if [[ -n "$fallback_url" ]]; then
      echo "      Trying fallback URL for $(basename "$dest")..."
      aria2c -c -x 4 -s 4 --max-tries=3 --retry-wait=3 --connect-timeout=20 -d "$(dirname "$dest")" -o "$(basename "$dest")" "$fallback_url" 2>/dev/null || rm -f "$dest" "${dest}.aria2"
    fi
  }

  # --- 24A. Curated Legally Open-Access Scientific Textbooks & Monographs (~1-2 GB) ---
  if [[ "$STAGE_24A_OPEN_ACCESS_BOOKS" -eq 1 ]]; then
    echo "    [Stage 24A] Downloading curated open-access ML, Math, Physics, Logic & Lean 4 books..."

    # 1. Machine Learning, Deep Learning, RL, Probability & Convex Optimization
    ML_BOOKS="$BOOKS_OPEN_ACCESS_DIR/01_ml_dl_rl"
    UDL_PDF_URL="$(curl -fsSL --connect-timeout 15 "https://udlbook.github.io/udlbook/" 2>/dev/null \
      | grep -oE 'https://github\.com/udlbook/udlbook/releases/download/[^"]+\.pdf' | head -n 1 || true)"
    fetch_oa_book "$ML_BOOKS/Prince_Understanding_Deep_Learning.pdf" \
      "${UDL_PDF_URL:-https://github.com/udlbook/udlbook/releases/latest/download/udlbook.pdf}"

    PML1_URL="$(curl -fsSL --connect-timeout 15 "https://api.github.com/repos/probml/pml-book/releases/latest" 2>/dev/null \
      | grep -oE 'https://github\.com/probml/pml-book/releases/download/[^"]+book1\.pdf' | head -n 1 || true)"
    [[ -n "$PML1_URL" ]] && fetch_oa_book "$ML_BOOKS/Murphy_Probabilistic_ML_Book1_Intro.pdf" "$PML1_URL"
    PML2_URL="$(curl -fsSL --connect-timeout 15 "https://api.github.com/repos/probml/pml2-book/releases/latest" 2>/dev/null \
      | grep -oE 'https://github\.com/probml/pml2-book/releases/download/[^"]+book2\.pdf' | head -n 1 || true)"
    [[ -n "$PML2_URL" ]] && fetch_oa_book "$ML_BOOKS/Murphy_Probabilistic_ML_Book2_Advanced.pdf" "$PML2_URL"

    fetch_oa_book "$ML_BOOKS/Deisenroth_Faisal_Ong_Mathematics_for_Machine_Learning.pdf" \
      "https://mml-book.github.io/book/mml-book.pdf"
    fetch_oa_book "$ML_BOOKS/Boyd_Vandenberghe_Convex_Optimization.pdf" \
      "https://web.stanford.edu/~boyd/cvxbook/bv_cvxbook.pdf"
    fetch_oa_book "$ML_BOOKS/Boyd_Vandenberghe_Convex_Optimization_Slides.pdf" \
      "https://web.stanford.edu/~boyd/cvxbook/bv_cvxslides.pdf"
    fetch_oa_book "$ML_BOOKS/MacKay_Information_Theory_Inference_Learning_Algorithms.pdf" \
      "https://www.inference.org.uk/itprnn/book.pdf"
    fetch_oa_book "$ML_BOOKS/Sutton_Barto_Reinforcement_Learning_2nd_Ed.pdf" \
      "http://incompleteideas.net/book/RLbook2020.pdf" \
      "http://incompleteideas.net/book/bookdraft2017nov5.pdf"
    fetch_oa_book "$ML_BOOKS/Vershynin_High_Dimensional_Probability_2nd_Ed.pdf" \
      "https://www.math.uci.edu/~rvershyn/papers/HDP-book/HDP-2.pdf"
    fetch_oa_book "$ML_BOOKS/Hastie_Tibshirani_Friedman_Elements_of_Statistical_Learning.pdf" \
      "https://hastie.su.domains/ElemStatLearn/printings/ESLII_print12_toc.pdf" \
      "https://esl.hohoweiya.xyz/book/The%20Elements%20of%20Statistical%20Learning.pdf"

    # 2. Pure & Applied Mathematics (Linear Algebra, Measure/Analysis, AG, Topology, Category Theory)
    MATH_BOOKS="$BOOKS_OPEN_ACCESS_DIR/02_math_algebra_topology_analysis"
    fetch_oa_book "$MATH_BOOKS/Axler_Linear_Algebra_Done_Right_4th_Ed_OA.pdf" \
      "https://linear.axler.net/LADR4e.pdf"
    fetch_oa_book "$MATH_BOOKS/Axler_Measure_Integration_Real_Analysis_OA.pdf" \
      "https://measure.axler.net/MIRA.pdf"
    fetch_oa_book "$MATH_BOOKS/Vakil_The_Rising_Sea_Foundations_of_Algebraic_Geometry.pdf" \
      "https://math.stanford.edu/~vakil/216blog/FOAGoct2125public.pdf" \
      "https://math.stanford.edu/~vakil/216blog/FOAGnov1817public.pdf"
    fetch_oa_book "$MATH_BOOKS/Hatcher_Algebraic_Topology.pdf" \
      "https://pi.math.cornell.edu/~hatcher/AT/AT.pdf"
    fetch_oa_book "$MATH_BOOKS/Hatcher_Vector_Bundles_and_K_Theory.pdf" \
      "https://pi.math.cornell.edu/~hatcher/VBKT/VB.pdf"
    fetch_oa_book "$MATH_BOOKS/Riehl_Category_Theory_in_Context.pdf" \
      "https://emilyriehl.github.io/files/context.pdf" \
      "https://math.jhu.edu/~eriehl/161/context.pdf"

    # 3. Theoretical Physics, QFT, GR, Gauge Theory, StatMech & Quantum Computation
    PHYS_BOOKS="$BOOKS_OPEN_ACCESS_DIR/03_physics_qft_quantum"
    fetch_oa_book "$PHYS_BOOKS/Tong_Quantum_Field_Theory.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/qft/qft.pdf" \
      "https://www.ippp.dur.ac.uk/~mspannow/files/Tong_QFT.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_Gauge_Theory.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/gaugetheory/gt.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_General_Relativity.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/gr/gr.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_Statistical_Physics.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/statphys/sp.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_String_Theory.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/string/string.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_Quantum_Hall_Effect.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/qhe/qhe.pdf"
    fetch_oa_book "$PHYS_BOOKS/Preskill_Topological_Quantum_Computation.pdf" \
      "https://www.preskill.caltech.edu/ph219/topological.pdf"
    fetch_oa_book "$PHYS_BOOKS/Preskill_Quantum_Computation_Ch1_to_6.pdf" \
      "https://www.lorentz.leidenuniv.nl/quantumcomputers/literature/preskill_1_to_6.pdf"

    # 4. Logic, Univalent Foundations (HoTT) & Lean 4 Open Books
    LOGIC_BOOKS="$BOOKS_OPEN_ACCESS_DIR/04_logic_hott_lean4"
    fetch_oa_book "$LOGIC_BOOKS/Open_Logic_Text_Complete.pdf" \
      "https://builds.openlogicproject.org/open-logic-complete.pdf"
    fetch_oa_book "$LOGIC_BOOKS/Open_Logic_Sets_Logic_Computation.pdf" \
      "https://builds.openlogicproject.org/courses/sets-logic-computation/slc-screen.pdf"
    fetch_oa_book "$LOGIC_BOOKS/HoTT_Book_Univalent_Foundations.pdf" \
      "https://hott.github.io/book/hott-online-1277-g3274cb3.pdf" \
      "https://homotopytypetheory.org/book/hott-online.pdf"

    cd "$LOGIC_BOOKS"
    LEAN_BOOK_REPOS=(
      "https://github.com/leanprover/theorem_proving_in_lean4.git"
      "https://github.com/leanprover-community/mathematics_in_lean.git"
      "https://github.com/leanprover-community/lean4-metaprogramming-book.git"
      "https://github.com/hrmacbeth/math2001.git"
    )
    for url in "${LEAN_BOOK_REPOS[@]}"; do
      name="$(basename "$url" .git)"
      [[ -d "$name" ]] || git clone --depth 1 "$url" "$name" || true
    done
  else
    echo "    [Stage 24A] Skipped (STAGE_24A_OPEN_ACCESS_BOOKS=0)"
  fi

  # --- 24B. Optional Peer-Reviewed Open-Access Monograph Harvester (OAPEN / DOAB API) ---
  cat << 'PYEOF' > "$LIB_ROOT/fetch_oapen_stem_books.py"
#!/usr/bin/env python3
"""
Optional legal Open-Access STEM Monograph Harvester via the official OAPEN / DOAB REST API.
Queries peer-reviewed CC-licensed books in Mathematics, Physics, Machine Learning, and CS,
saving PDFs directly into $BOOKS_OPEN_ACCESS_DIR/05_oapen_doab_stem/.
"""
import argparse
import json
import os
import re
import shutil
import urllib.parse
import urllib.request
from pathlib import Path

BOOKS_DIR = Path(os.environ.get("BOOKS_DIR", "/mnt/lab-hdd/lab-data/books"))
OUT_DIR = BOOKS_DIR / "open_access/05_oapen_doab_stem"

QUERIES = [
    "mathematics",
    "algebraic geometry",
    "quantum mechanics",
    "machine learning",
    "functional analysis",
    "differential geometry",
    "topology",
    "optimization",
]


def safe_name(text: str, max_len: int = 90) -> str:
    clean = re.sub(r"[^A-Za-z0-9._-]+", "_", text).strip("_")
    return clean[:max_len] or "oapen_book"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--max-books", type=int, default=int(os.environ.get("OAPEN_MAX_BOOKS", "150")))
    args = ap.parse_args()

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    per_q = max(10, args.max_books // len(QUERIES))
    downloaded = 0
    seen_handles = set()

    for q in QUERIES:
        if downloaded >= args.max_books:
            break
        api_url = (
            "https://library.oapen.org/rest/search?"
            + urllib.parse.urlencode({"query": f'dc.subject:"{q}" AND dc.language.iso:eng', "expand": "bitstreams", "limit": per_q})
        )
        try:
            req = urllib.request.Request(api_url, headers={"Accept": "application/json", "User-Agent": "OffGridResearchLab/1.0"})
            with urllib.request.urlopen(req, timeout=30) as resp:
                items = json.loads(resp.read().decode("utf-8", errors="ignore"))
        except Exception as exc:
            print(f"    [WARN] OAPEN query '{q}' skipped: {exc}", flush=True)
            continue

        for item in items:
            if downloaded >= args.max_books:
                break
            handle = str(item.get("handle") or item.get("uuid") or "")
            if not handle or handle in seen_handles:
                continue
            seen_handles.add(handle)
            title = str(item.get("name") or handle)
            pdf_bs = None
            for bs in item.get("bitstreams") or []:
                if str(bs.get("mimeType", "")).lower() == "application/pdf" and str(bs.get("bundleName", "")).upper() == "ORIGINAL":
                    pdf_bs = bs
                    break
            if not pdf_bs or not pdf_bs.get("retrieveLink"):
                continue
            dest = OUT_DIR / f"{safe_name(title)}.pdf"
            if dest.exists() and dest.stat().st_size > 32768:
                downloaded += 1
                continue
            dl_url = "https://library.oapen.org" + str(pdf_bs["retrieveLink"])
            tmp = dest.with_suffix(".pdf.part")
            try:
                req = urllib.request.Request(dl_url, headers={"User-Agent": "OffGridResearchLab/1.0"})
                with urllib.request.urlopen(req, timeout=90) as r, open(tmp, "wb") as f:
                    shutil.copyfileobj(r, f)
                if tmp.stat().st_size > 32768:
                    tmp.replace(dest)
                    downloaded += 1
                    print(f"    [{downloaded}/{args.max_books}] Saved OAPEN OA book: {dest.name}", flush=True)
                else:
                    tmp.unlink(missing_ok=True)
            except Exception:
                tmp.unlink(missing_ok=True)

    print(f">>> OAPEN/DOAB STEM OA harvest complete: {downloaded} books in {OUT_DIR}", flush=True)


if __name__ == "__main__":
    main()
PYEOF

  if [[ "$STAGE_24B_OAPEN_BULK" -eq 1 ]]; then
    echo "    [Stage 24B] Harvesting up to $OAPEN_MAX_BOOKS peer-reviewed STEM OA monographs via OAPEN/DOAB API..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/fetch_oapen_stem_books.py" \
      --max-books "$OAPEN_MAX_BOOKS" | tee -a "$LIB_ROOT/logs/fetch_oapen_books.log" || true
  else
    echo "    [Stage 24B] Optional OAPEN/DOAB bulk harvest skipped (set STAGE_24B_OAPEN_BULK=1 to enable)."
  fi

  # --- 24D. Full MIT OpenCourseWare Archive (Option 2: ALL ~2,588 Courses, Zero Video, ~65-85 GB HDD) ---
  cat << 'PYEOF' > "$LIB_ROOT/harvest_mit_ocw.py"
#!/usr/bin/env python3
"""
Resumable, Polite MIT OpenCourseWare (MIT OCW) Full-Catalog Archiver (No Video).
- Default (MIT_OCW_DEPTS=""): Option 2 — harvests ALL ~2,588+ MIT OCW courses (CC BY-NC-SA 4.0)
  with ZERO video/audio files (~65-85 GB extracted on 12 TB HDD).
- Optional filter: pass --depts "18 8 6 3 15" (or set MIT_OCW_DEPTS) to restrict to specific departments.
- Discovery:
    1. Official MIT Learn Catalog API (`https://api.learn.mit.edu/api/v1/courses/?platform=ocw&limit=100`)
    2. Automatic fallback to `https://ocw.mit.edu/sitemap.xml` if API schema/reachability changes.
- Download & Extraction:
    - Resolves exact course `.zip` URL from `<course_url>download/` HTML (falls back to `<course_url><slug>.zip`).
    - Strictly skips any audio/video extensions (`.mp4`, `.mov`, `.mkv`, `.avi`, `.webm`, `.mp3`, `.wav`, `.m4a`).
    - Extracts directly into `$BOOKS_OPEN_ACCESS_DIR/06_mit_ocw/<dept>/<course_slug>/` so `index_books.py`
      automatically indexes every lecture note PDF, open textbook, problem set, exam solution & `.tex` file!
    - Tracks every course in SQLite WAL (`$BOOKS_OPEN_ACCESS_DIR/06_mit_ocw/manifest.sqlite`) for 100% resumability.
"""
import argparse
import concurrent.futures
import json
import os
import re
import shutil
import signal
import sqlite3
import time
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

BOOKS_DIR = Path(os.environ.get("BOOKS_DIR", "/mnt/lab-hdd/lab-data/books"))
OCW_ROOT = BOOKS_DIR / "open_access/06_mit_ocw"
DB_PATH = OCW_ROOT / "manifest.sqlite"
TMP_DIR = OCW_ROOT / "_tmp_zips"

DEFAULT_DEPTS = os.environ.get("MIT_OCW_DEPTS", "").strip()
DEFAULT_WORKERS = int(os.environ.get("MIT_OCW_WORKERS", "4"))
DEFAULT_DELAY = float(os.environ.get("MIT_OCW_DELAY", "0.4"))
KEEP_ZIPS = os.environ.get("MIT_OCW_KEEP_ZIPS", "0") == "1"

UA = "OffGridResearchLab/1.0 (Personal Academic Archive; CC-BY-NC-SA)"
VIDEO_AUDIO_EXTS = {".mp4", ".mov", ".avi", ".mkv", ".webm", ".wmv", ".flv", ".m4v", ".mp3", ".wav", ".m4a", ".ogg", ".flac"}
COURSE_SLUG_RE = re.compile(r"/courses/([A-Za-z0-9._-]+)/?")
ZIP_HREF_RE = re.compile(r'href="([^"]+\.zip)"', re.IGNORECASE)

_STOP = False


def _on_signal(signum, _frame):
    global _STOP
    _STOP = True
    print(f"\n[{ts()}] [SIGNAL {signum}] Graceful stop requested — finishing in-flight courses & committing SQLite...", flush=True)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def infer_dept(course_slug: str, api_depts: list | None = None) -> str:
    """Derive clean department code (e.g. '18', '8', '6', '21M', 'RES', 'STS') from API or slug."""
    if api_depts:
        first = api_depts[0]
        if isinstance(first, dict):
            code = str(first.get("department_id") or first.get("id") or first.get("name") or "").strip()
        else:
            code = str(first).strip()
        if code:
            clean = re.sub(r"[^A-Za-z0-9._-]+", "_", code).strip("_")
            if clean:
                return clean
    head = course_slug.split("-", 1)[0].upper()
    if head in {"RES", "ES", "EC", "HST", "MAS", "IDS", "STS", "ESD", "CMS", "WGS", "SCM", "SP", "AS", "MS", "NS"}:
        return head
    m = re.match(r"^(\d+[A-Z]?)$", head)
    if m:
        return m.group(1)
    return "misc"


def parse_zip_url_from_download_html(html: str, course_url: str, slug: str) -> str:
    """Extract the official 'Download Course' package ZIP URL from a course's `/download/` HTML page."""
    base = course_url.rstrip("/") + "/"
    candidates = ZIP_HREF_RE.findall(html)
    # 1. Prefer an exact `<slug>.zip` link (the main full-course package, not small homework attachment zips)
    for href in candidates:
        if f"{slug}.zip" in href.lower():
            return urllib.parse.urljoin(base, href)
    # 2. Prefer a link near `download-course` or `/courses/<slug>/` root (not `/static_resources/`)
    for href in candidates:
        low = href.lower()
        if "/static_resources/" not in low and "/ans7870/" not in low and low.endswith(".zip"):
            return urllib.parse.urljoin(base, href)
    # 3. Deterministic fallback for MIT OCW Hugo static site convention
    return f"https://ocw.mit.edu/courses/{slug}/{slug}.zip"


def init_db() -> sqlite3.Connection:
    OCW_ROOT.mkdir(parents=True, exist_ok=True)
    TMP_DIR.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(DB_PATH), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS ocw_courses (
            slug TEXT PRIMARY KEY,
            dept TEXT NOT NULL,
            course_number TEXT,
            title TEXT,
            course_url TEXT NOT NULL,
            zip_url TEXT,
            local_dir TEXT,
            files_extracted INTEGER DEFAULT 0,
            bytes_extracted INTEGER DEFAULT 0,
            status TEXT DEFAULT 'pending',
            error_msg TEXT,
            updated_at REAL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_ocw_status ON ocw_courses(status);")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_ocw_dept ON ocw_courses(dept);")
    conn.commit()
    return conn


def _http_get_bytes(url: str, timeout: int = 30) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json,text/html,application/xml,*/*"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def discover_via_learn_api(conn: sqlite3.Connection) -> int:
    """Paginate the official MIT Learn API for all platform=ocw courses."""
    next_url = "https://api.learn.mit.edu/api/v1/courses/?platform=ocw&limit=100"
    total_seen = 0
    page = 0
    while next_url and not _STOP:
        page += 1
        try:
            raw = _http_get_bytes(next_url, timeout=30)
            data = json.loads(raw.decode("utf-8", errors="ignore"))
        except Exception as exc:
            print(f"[{ts()}] [WARN] MIT Learn API page {page} failed ({exc}); stopping API scan.", flush=True)
            break

        results = data.get("results") or []
        if not results:
            break
        batch = []
        for item in results:
            url = str(item.get("url") or "").strip()
            if not url:
                continue
            m = COURSE_SLUG_RE.search(url)
            if not m:
                continue
            slug = m.group(1).strip("/")
            dept = infer_dept(slug, item.get("departments"))
            cnum = str(item.get("readable_id") or "").strip()
            title = " ".join(str(item.get("title") or slug).split())
            course_url = url if url.startswith("http") else f"https://ocw.mit.edu{url}"
            if not course_url.endswith("/"):
                course_url += "/"
            local_dir = str(OCW_ROOT / dept / slug)
            batch.append((slug, dept, cnum, title, course_url, local_dir, time.time()))
        if batch:
            conn.executemany(
                """
                INSERT OR IGNORE INTO ocw_courses
                (slug, dept, course_number, title, course_url, local_dir, status, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
                """,
                batch,
            )
            conn.commit()
            total_seen += len(batch)
        if page % 5 == 0 or not data.get("next"):
            print(f"[{ts()}] [Catalog API] Page {page}: discovered {total_seen:,d} MIT OCW courses so far...", flush=True)
        next_url = data.get("next")
        time.sleep(0.15)
    return total_seen


def discover_via_sitemap(conn: sqlite3.Connection) -> int:
    """Fallback catalog discovery via official https://ocw.mit.edu/sitemap.xml."""
    print(f"[{ts()}] [Sitemap Fallback] Reading https://ocw.mit.edu/sitemap.xml ...", flush=True)
    added = 0
    try:
        xml_bytes = _http_get_bytes("https://ocw.mit.edu/sitemap.xml", timeout=45)
        root = ET.fromstring(xml_bytes)
        locs = [el.text.strip() for el in root.iter() if el.tag.endswith("loc") and el.text]
        slugs = set()
        for loc in locs:
            m = COURSE_SLUG_RE.search(loc)
            if m:
                slugs.add(m.group(1).strip("/"))
        batch = []
        for slug in sorted(slugs):
            dept = infer_dept(slug)
            course_url = f"https://ocw.mit.edu/courses/{slug}/"
            batch.append((slug, dept, "", slug.replace("-", " "), course_url, str(OCW_ROOT / dept / slug), time.time()))
        if batch:
            conn.executemany(
                """
                INSERT OR IGNORE INTO ocw_courses
                (slug, dept, course_number, title, course_url, local_dir, status, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
                """,
                batch,
            )
            conn.commit()
            added = len(batch)
        print(f"[{ts()}] [Sitemap Fallback] Recorded {added:,d} unique MIT OCW course slugs.", flush=True)
    except Exception as exc:
        print(f"[{ts()}] [WARN] Sitemap fallback failed: {exc}", flush=True)
    return added


def _safe_extract_no_video(zip_path: Path, dest_dir: Path) -> tuple[int, int]:
    """Extract course ZIP safely (zip-slip protected) while strictly omitting any video/audio files."""
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest_resolved = dest_dir.resolve()
    files_ok = 0
    bytes_ok = 0
    with zipfile.ZipFile(zip_path, "r") as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            ext = Path(info.filename).suffix.lower()
            if ext in VIDEO_AUDIO_EXTS:
                continue
            target = (dest_dir / info.filename).resolve()
            if dest_resolved not in target.parents and target != dest_resolved:
                continue  # Zip-slip guard
            target.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(info, "r") as src_f, open(target, "wb") as dst_f:
                shutil.copyfileobj(src_f, dst_f)
            files_ok += 1
            bytes_ok += info.file_size
    return files_ok, bytes_ok


def _download_one_course(row: tuple[str, str, str, float]) -> tuple[str, str, str, int, int, str]:
    slug, course_url, local_dir_str, delay_s = row
    if _STOP:
        return (slug, "", "pending", 0, 0, "")
    dest_dir = Path(local_dir_str)
    marker = dest_dir / ".ocw_extracted_ok"
    if marker.exists():
        return (slug, "", "done", 0, 0, "")

    dl_page_url = course_url.rstrip("/") + "/download/"
    zip_candidates = []
    try:
        html = _http_get_bytes(dl_page_url, timeout=30).decode("utf-8", errors="ignore")
        zip_candidates.append(parse_zip_url_from_download_html(html, course_url, slug))
    except Exception:
        pass
    fallback_zip = f"https://ocw.mit.edu/courses/{slug}/{slug}.zip"
    if fallback_zip not in zip_candidates:
        zip_candidates.append(fallback_zip)

    tmp_zip = TMP_DIR / f"{slug}.zip.part"
    final_zip = TMP_DIR / f"{slug}.zip"
    last_err = ""

    for zurl in zip_candidates:
        for attempt in range(2):
            if _STOP:
                tmp_zip.unlink(missing_ok=True)
                return (slug, zurl, "pending", 0, 0, "")
            try:
                req = urllib.request.Request(zurl, headers={"User-Agent": UA})
                with urllib.request.urlopen(req, timeout=180) as resp, open(tmp_zip, "wb") as out_f:
                    shutil.copyfileobj(resp, out_f)
                if tmp_zip.stat().st_size > 2048 and zipfile.is_zipfile(tmp_zip):
                    tmp_zip.replace(final_zip)
                    files_ok, bytes_ok = _safe_extract_no_video(final_zip, dest_dir)
                    marker.write_text(f"{zurl}\nfiles={files_ok}\nbytes={bytes_ok}\n", encoding="utf-8")
                    if not KEEP_ZIPS:
                        final_zip.unlink(missing_ok=True)
                    if delay_s > 0:
                        time.sleep(delay_s)
                    return (slug, zurl, "done", files_ok, bytes_ok, "")
                last_err = f"Invalid or tiny zip ({tmp_zip.stat().st_size} B)"
            except Exception as exc:
                last_err = str(exc)[:220]
                time.sleep(1.5 * (attempt + 1))
            finally:
                tmp_zip.unlink(missing_ok=True)

    return (slug, zip_candidates[0] if zip_candidates else "", "failed", 0, 0, last_err)


def main() -> None:
    signal.signal(signal.SIGINT, _on_signal)
    signal.signal(signal.SIGTERM, _on_signal)

    ap = argparse.ArgumentParser(description="Polite, resumable MIT OpenCourseWare full-catalog downloader (no video)")
    ap.add_argument("--catalog-only", action="store_true", help="Only build/refresh SQLite course catalog")
    ap.add_argument("--retry-failed", action="store_true", help="Reset previously failed courses back to pending")
    ap.add_argument("--depts", default=DEFAULT_DEPTS, help="Space-separated dept filter (empty = ALL MIT OCW courses)")
    ap.add_argument("--workers", type=int, default=DEFAULT_WORKERS)
    ap.add_argument("--delay", type=float, default=DEFAULT_DELAY)
    ap.add_argument("--max-courses", type=int, default=0, help="Optional cap for testing (0 = unlimited)")
    args = ap.parse_args()

    conn = init_db()
    existing_cnt = conn.execute("SELECT COUNT(*) FROM ocw_courses").fetchone()[0]
    if existing_cnt < 100 or args.catalog_only:
        seen = discover_via_learn_api(conn)
        if seen < 100:
            discover_via_sitemap(conn)

    if args.retry_failed:
        conn.execute("UPDATE ocw_courses SET status = 'pending', error_msg = '' WHERE status = 'failed'")
        conn.commit()

    total_cat = conn.execute("SELECT COUNT(*) FROM ocw_courses").fetchone()[0]
    done_cat = conn.execute("SELECT COUNT(*) FROM ocw_courses WHERE status = 'done'").fetchone()[0]
    print(f"[{ts()}] MIT OCW Catalog: {total_cat:,d} total courses | {done_cat:,d} already downloaded & extracted", flush=True)

    if args.catalog_only:
        conn.close()
        return

    dept_list = [d.strip().upper() for d in args.depts.split() if d.strip()]
    if dept_list:
        placeholders = ",".join("?" for _ in dept_list)
        pending = conn.execute(
            f"SELECT slug, course_url, local_dir FROM ocw_courses WHERE status = 'pending' AND UPPER(dept) IN ({placeholders}) ORDER BY dept, slug",
            dept_list,
        ).fetchall()
        print(f"[{ts()}] Department filter active ({dept_list}): {len(pending):,d} pending courses.", flush=True)
    else:
        pending = conn.execute(
            "SELECT slug, course_url, local_dir FROM ocw_courses WHERE status = 'pending' ORDER BY dept, slug"
        ).fetchall()
        print(f"[{ts()}] Full MIT OCW Catalog (Option 2 — ALL courses, NO video): {len(pending):,d} pending courses.", flush=True)

    if args.max_courses > 0:
        pending = pending[: args.max_courses]
    if not pending:
        print(f"[{ts()}] All requested MIT OCW courses are already archived in {OCW_ROOT}!", flush=True)
        conn.close()
        return

    work = [(slug, url, ldir, args.delay) for slug, url, ldir in pending]
    t0 = time.time()
    ok_now = 0
    fail_now = 0
    bytes_now = 0
    batch = []

    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.workers)) as ex:
        for idx, (slug, zurl, status, f_cnt, b_cnt, err) in enumerate(ex.map(_download_one_course, work), 1):
            if status == "done":
                ok_now += 1
                bytes_now += b_cnt
            elif status == "failed":
                fail_now += 1
            batch.append((zurl, f_cnt, b_cnt, status, err, time.time(), slug))
            if len(batch) >= 20:
                conn.executemany(
                    "UPDATE ocw_courses SET zip_url=?, files_extracted=?, bytes_extracted=?, status=?, error_msg=?, updated_at=? WHERE slug=?",
                    batch,
                )
                conn.commit()
                batch.clear()
            if idx % 25 == 0 or idx == len(work):
                gb = bytes_now / (1024 ** 3)
                elapsed_m = (time.time() - t0) / 60.0
                print(
                    f"[{ts()}] MIT OCW progress: {idx:,d}/{len(work):,d} | ok={ok_now:,d} | failed={fail_now:,d} | "
                    f"extracted={gb:.2f} GB | elapsed={elapsed_m:.1f} min",
                    flush=True,
                )
    if batch:
        conn.executemany(
            "UPDATE ocw_courses SET zip_url=?, files_extracted=?, bytes_extracted=?, status=?, error_msg=?, updated_at=? WHERE slug=?",
            batch,
        )
        conn.commit()

    conn.close()
    print(
        f"[{ts()}] >>> MIT OCW harvest finished: +{ok_now:,d} courses extracted ({bytes_now / (1024**3):.2f} GB, 0 video files) -> {OCW_ROOT}",
        flush=True,
    )


if __name__ == "__main__":
    main()
PYEOF

  if [[ "$STAGE_24D_MIT_OCW" -eq 1 ]]; then
    echo "    [Stage 24D] Harvesting MIT OpenCourseWare courses (Option 2: ALL courses, NO video; polite & resumable)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_mit_ocw.py" \
      | tee -a "$LIB_ROOT/logs/harvest_mit_ocw.log" || true
  else
    echo "    [Stage 24D] Skipped (STAGE_24D_MIT_OCW=0)"
  fi

  # --- 24C. Drop-In README + Incremental Multi-Format Book Indexer (`index_books.py`) ---
  cat << 'EOF' > "$BOOKS_PERSONAL_DIR/README_PUT_YOUR_BOOKS_HERE.txt"
Drop your own scientific books and lecture notes anywhere inside this folder (subfolders allowed!).
Supported formats: .pdf, .epub, .xps, .fb2, .md, .txt, .tex

To index newly added or updated books into your local Qdrant RAG (100% offline-safe):
  /srv/lab/scripts/index-personal-books.sh

Or re-run Stage 24 of setup_offgrid_postllm_lab-v38.sh (or pass PERSONAL_BOOKS_SRC=/path/to/your_books).
Once indexed, Kilo Code & NemoChonk 95B can search and read them via:
  - search_books(query, source_tier="personal")
  - list_books(source_tier="personal")
  - read_book_pages(book_path, start_page, end_page)
EOF

  cat << 'PYEOF' > "$LIB_ROOT/index_books.py"
#!/usr/bin/env python3
"""
Checkpointed, Incremental, Multi-Format Scientific Book Indexer for Qdrant (`scientific_books_library`).
Indexes:
  1. $BOOKS_DIR/open_access/** (source_tier="open_access")
  2. $BOOKS_DIR/personal/**    (source_tier="personal" — YOUR OWN DROP-IN BOOKS!)
  3. $ARXIV_DOMAINS_DIR/living_libraries/lurie_texts/** (source_tier="open_access", domain="lurie_monographs")

Supported formats: .pdf, .epub, .xps, .fb2 (via PyMuPDF page-aware extraction), plus .md, .txt, .tex.
- Tracks every book by (file_path, mtime_ns, size_bytes) in $LIB_ROOT/index_state.sqlite (`books_done`).
- Re-running after dropping new books into /srv/lab/books/personal/ skips all already-indexed books
  in <1s and ONLY embeds the new/modified files (100% offline-safe once bge-m3 is cached!).
"""
import argparse
import gc
import os
import re
import signal
import sqlite3
import time
import uuid
import zipfile
from html import unescape
from pathlib import Path

import fitz  # PyMuPDF (supports PDF, EPUB, XPS, FB2)
import torch
from qdrant_client import QdrantClient, models
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
BOOKS_DIR = Path(os.environ.get("BOOKS_DIR", "/mnt/lab-hdd/lab-data/books"))
ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains"))
QDRANT_URL = os.environ.get("QDRANT_URL", "http://127.0.0.1:6333")
STATE_DB = LIB_ROOT / "index_state.sqlite"
COLLECTION = "scientific_books_library"

SUPPORTED_EXTS = {".pdf", ".epub", ".xps", ".fb2", ".md", ".txt", ".tex"}
SKIP_NAMES = {"README_PUT_YOUR_BOOKS_HERE.txt", "README.md", "LICENSE", "LICENSE.md"}
SKIP_DIRS = {".git", ".lake", "node_modules", "__pycache__", "build"}

_STOP_REQUESTED = False


def _handle_signal(signum, _frame):
    global _STOP_REQUESTED
    _STOP_REQUESTED = True
    print(f"\n[{ts()}] [SIGNAL {signum}] Finishing active book & saving SQLite checkpoint...", flush=True)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def init_state_db() -> sqlite3.Connection:
    STATE_DB.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(STATE_DB), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA busy_timeout=60000;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS books_done (
            file_path TEXT PRIMARY KEY,
            source_tier TEXT NOT NULL,
            domain TEXT NOT NULL,
            book_title TEXT NOT NULL,
            mtime_ns INTEGER NOT NULL,
            size_bytes INTEGER NOT NULL,
            page_count INTEGER NOT NULL,
            chunk_count INTEGER NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.commit()
    return conn


def ensure_collection(client: QdrantClient, reset: bool) -> None:
    if reset and client.collection_exists(COLLECTION):
        print(f"[{ts()}] --reset requested: clearing '{COLLECTION}'...", flush=True)
        client.delete_collection(COLLECTION)
    if not client.collection_exists(COLLECTION):
        try:
            client.create_collection(
                collection_name=COLLECTION,
                vectors_config=models.VectorParams(size=1024, distance=models.Distance.COSINE, on_disk=True),
                quantization_config=models.ScalarQuantization(
                    scalar=models.ScalarQuantizationConfig(type=models.ScalarType.INT8, quantile=0.99, always_ram=True)
                ),
            )
            for field in ("source_tier", "domain", "book_title"):
                client.create_payload_index(COLLECTION, field, models.PayloadSchemaType.KEYWORD)
        except Exception as exc:
            if not client.collection_exists(COLLECTION):
                raise exc


def clean_title(path: Path) -> str:
    parts = path.parts
    if "06_mit_ocw" in parts:
        idx = parts.index("06_mit_ocw")
        # Layout: .../06_mit_ocw/<dept>/<course_slug>/.../<file>
        if idx + 2 < len(parts):
            course_slug = parts[idx + 2]
            fname = re.sub(r"^[0-9a-f]{24,}_", "", path.stem)
            clean_fname = re.sub(r"[_-]+", " ", fname).strip()
            return f"MIT OCW {course_slug} — {clean_fname}"
    return re.sub(r"[_\-]+", " ", path.stem).strip()


def extract_book_chunks(book_path: Path, chunk_size: int = 1800, overlap: int = 250) -> tuple[int, list[dict]]:
    ext = book_path.suffix.lower()
    chunks: list[dict] = []

    if ext in {".pdf", ".epub", ".xps", ".fb2"}:
        try:
            doc = fitz.open(str(book_path))
            page_count = len(doc)
            buf = ""
            buf_page_start = 1
            for pg_idx in range(page_count):
                pg_num = pg_idx + 1
                pg_txt = doc[pg_idx].get_text() or ""
                if not pg_txt.strip():
                    continue
                if not buf:
                    buf_page_start = pg_num
                buf = (buf + "\n" + pg_txt) if buf else pg_txt
                while len(buf) >= chunk_size:
                    piece = buf[:chunk_size].strip()
                    if len(piece) >= 60:
                        chunks.append({
                            "page_start": buf_page_start,
                            "page_end": pg_num,
                            "text": piece,
                        })
                    buf = buf[chunk_size - overlap :]
                    buf_page_start = pg_num
            if len(buf.strip()) >= 60:
                chunks.append({
                    "page_start": buf_page_start,
                    "page_end": page_count,
                    "text": buf.strip(),
                })
            doc.close()
            return page_count, chunks
        except Exception as exc:
            if ext == ".epub":
                try:
                    texts = []
                    with zipfile.ZipFile(book_path, "r") as zf:
                        for name in sorted(zf.namelist()):
                            if name.lower().endswith((".xhtml", ".html", ".htm")):
                                raw = zf.read(name).decode("utf-8", errors="ignore")
                                stripped = re.sub(r"<[^>]+>", " ", raw)
                                texts.append(re.sub(r"\s+", " ", unescape(stripped)).strip())
                    full_txt = "\n\n".join(t for t in texts if t)
                    i = 0
                    while i < len(full_txt):
                        piece = full_txt[i : i + chunk_size].strip()
                        if len(piece) >= 60:
                            chunks.append({"page_start": 0, "page_end": 0, "text": piece})
                        i += chunk_size - overlap
                    return len(texts), chunks
                except Exception:
                    pass
            print(f"    [WARN] Failed to extract {book_path.name}: {exc}", flush=True)
            return 0, []

    try:
        full_txt = book_path.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return 0, []
    i = 0
    while i < len(full_txt):
        piece = full_txt[i : i + chunk_size].strip()
        if len(piece) >= 60:
            v_page = (i // 3000) + 1
            chunks.append({"page_start": v_page, "page_end": v_page + 1, "text": piece})
        i += chunk_size - overlap
    return max(1, len(full_txt) // 3000), chunks


def discover_books(only_tier: str = "") -> list[tuple[str, str, Path]]:
    roots = [
        ("open_access", BOOKS_DIR / "open_access"),
        ("personal", BOOKS_DIR / "personal"),
        ("open_access", ARXIV_DOMAINS_DIR / "living_libraries/lurie_texts"),
    ]
    found: list[tuple[str, str, Path]] = []
    seen = set()
    for tier, root in roots:
        if only_tier and tier != only_tier:
            continue
        if not root.exists():
            continue
        for p in sorted(root.rglob("*")):
            if not p.is_file():
                continue
            if any(part in SKIP_DIRS for part in p.parts):
                continue
            if p.name in SKIP_NAMES or p.suffix.lower() not in SUPPORTED_EXTS:
                continue
            rp = str(p.resolve())
            if rp in seen:
                continue
            seen.add(rp)
            try:
                rel_parts = p.relative_to(root).parts
                domain = rel_parts[0] if len(rel_parts) > 1 else (root.name if root.name == "lurie_texts" else "general")
            except Exception:
                domain = "general"
            found.append((tier, domain, p))
    return found


def main() -> None:
    signal.signal(signal.SIGINT, _handle_signal)
    signal.signal(signal.SIGTERM, _handle_signal)

    ap = argparse.ArgumentParser(description="Incremental multi-format scientific book Qdrant indexer")
    ap.add_argument("--tier", choices=["", "open_access", "personal"], default="", help="Restrict to one book tier")
    ap.add_argument("--shard", default="0/1", help="Deterministic file shard i/N for dual-GPU workers (e.g. 0/2, 1/2)")
    ap.add_argument("--batch-size", type=int, default=int(os.environ.get("BOOKS_EMBED_BATCH", "96")))
    ap.add_argument("--reset", action="store_true", help="Wipe collection and SQLite checkpoint before re-indexing")
    args = ap.parse_args()

    shard_idx, shard_total = (int(x) for x in args.shard.split("/"))
    assert 0 <= shard_idx < shard_total
    tag = f"[Books Shard {shard_idx+1}/{shard_total}]"

    conn = init_state_db()
    if args.reset and shard_idx == 0:
        conn.execute("DELETE FROM books_done")
        conn.commit()

    client = QdrantClient(url=QDRANT_URL, timeout=120)
    ensure_collection(client, reset=(args.reset and shard_idx == 0))

    done_map = {
        r[0]: (r[1], r[2])
        for r in conn.execute("SELECT file_path, mtime_ns, size_bytes FROM books_done")
    }
    all_books = discover_books(args.tier)
    pending = []
    skipped = 0
    for b_idx, (tier, domain, bpath) in enumerate(all_books):
        if b_idx % shard_total != shard_idx:
            continue
        try:
            st = bpath.stat()
        except OSError:
            continue
        if st.st_size < 128:
            continue
        prev = done_map.get(str(bpath))
        if prev is not None and prev == (st.st_mtime_ns, st.st_size):
            skipped += 1
            continue
        pending.append((tier, domain, bpath, st.st_mtime_ns, st.st_size))

    print(
        f"[{ts()}] Scientific Books: {len(all_books)} discovered | {skipped} ALREADY indexed (skipped) | {len(pending)} pending",
        flush=True,
    )
    if not pending:
        print(f"[{ts()}] All books in '{COLLECTION}' are up to date!", flush=True)
        conn.close()
        return

    model_dir = MODELS_DIR / "embeddings/bge-m3"
    use_bf16 = torch.cuda.is_available()
    model_kwargs = {"torch_dtype": torch.bfloat16} if use_bf16 else {}
    embedder = SentenceTransformer(
        str(model_dir) if model_dir.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
        local_files_only=model_dir.exists(),
    )
    embedder.max_seq_length = 1024
    print(f"[{ts()}] Loaded bge-m3 on device={embedder.device} (bf16={use_bf16})", flush=True)

    for idx, (tier, domain, bpath, mtime_ns, size_bytes) in enumerate(pending, 1):
        if _STOP_REQUESTED:
            break
        t0 = time.time()
        title = clean_title(bpath)
        page_count, chunks = extract_book_chunks(bpath)
        if not chunks:
            conn.execute(
                "INSERT OR REPLACE INTO books_done VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?)",
                (str(bpath), tier, domain, title, mtime_ns, size_bytes, page_count, time.time()),
            )
            conn.commit()
            continue

        for w_start in range(0, len(chunks), 256):
            window = chunks[w_start : w_start + 256]
            texts = [f"[{title} | pp.{c['page_start']}-{c['page_end']}]\n{c['text']}" for c in window]
            vecs = embedder.encode(
                texts,
                batch_size=args.batch_size,
                normalize_embeddings=True,
                show_progress_bar=False,
            )
            pts = [
                models.PointStruct(
                    id=str(uuid.uuid5(uuid.NAMESPACE_URL, f"book:{bpath}:{w_start + j}")),
                    vector=v.tolist(),
                    payload={
                        "source_tier": tier,
                        "domain": domain,
                        "book_title": title,
                        "file_path": str(bpath),
                        "page_start": c["page_start"],
                        "page_end": c["page_end"],
                        "chunk_idx": w_start + j,
                        "text": c["text"],
                    },
                )
                for j, (c, v) in enumerate(zip(window, vecs))
            ]
            client.upsert(collection_name=COLLECTION, points=pts, wait=False)
            del vecs, pts

        conn.execute(
            "INSERT OR REPLACE INTO books_done VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (str(bpath), tier, domain, title, mtime_ns, size_bytes, page_count, len(chunks), time.time()),
        )
        conn.commit()
        if idx % 10 == 0:
            gc.collect()
            if torch.cuda.is_available():
                torch.cuda.empty_cache()
        print(
            f"[{ts()}] [{idx:3d}/{len(pending):3d}] Indexed [{tier}/{domain}] {title} "
            f"({page_count} pp, {len(chunks)} chunks) in {time.time() - t0:.1f}s",
            flush=True,
        )

    conn.close()
    print(f"[{ts()}] >>> Finished indexing scientific books into Qdrant collection '{COLLECTION}'.", flush=True)


if __name__ == "__main__":
    main()
PYEOF

  # Standalone 100%-offline helper script to sync & index new personal books anytime after air-gapping!
  cat << EOF > "$SSD_ROOT/scripts/index-personal-books.sh"
#!/usr/bin/env bash
set -euo pipefail
# Sync an optional source directory (passed as \$1) into $BOOKS_PERSONAL_DIR and incrementally index
# all newly dropped PDF / EPUB / MD / TXT / TEX books into loopback Qdrant (scientific_books_library).
if [[ -n "\${1:-}" && -d "\$1" ]]; then
  echo ">>> Copying personal books from \$1 -> $BOOKS_PERSONAL_DIR ..."
  rsync -ah --info=progress2 "\$1/" "$BOOKS_PERSONAL_DIR/"
fi
echo ">>> Ensuring loopback Qdrant server ($QDRANT_URL) is running..."
curl -fsS "$QDRANT_URL/collections" >/dev/null 2>&1 || "$SSD_ROOT/scripts/start-local-services.sh"
echo ">>> Incrementally indexing open-access & personal books into Qdrant..."
BOOKS_DIR="$BOOKS_DIR" LIB_ROOT="$LIB_ROOT" MODELS_DIR="$MODELS_DIR" \\
ARXIV_DOMAINS_DIR="$ARXIV_DOMAINS_DIR" QDRANT_URL="$QDRANT_URL" \\
PYTHONUNBUFFERED=1 "$ANACONDA_DIR/envs/lab-library-mcp/bin/python" -u "$LIB_ROOT/index_books.py" "\${@:2}"
EOF
  chmod +x "$SSD_ROOT/scripts/index-personal-books.sh"

  if [[ "$STAGE_24C_SYNC_AND_INDEX_BOOKS" -eq 1 ]]; then
    if [[ -n "$PERSONAL_BOOKS_SRC" && -d "$PERSONAL_BOOKS_SRC" ]]; then
      echo "    [Stage 24C] Syncing personal books from $PERSONAL_BOOKS_SRC -> $BOOKS_PERSONAL_DIR ..."
      rsync -ah --info=progress2 "$PERSONAL_BOOKS_SRC/" "$BOOKS_PERSONAL_DIR/"
    fi
    ensure_qdrant_running
    GPU_CNT="$(conda run -n lab-library-mcp python -c 'import torch; print(torch.cuda.device_count())' 2>/dev/null || echo 1)"
    if [[ "$GPU_CNT" -ge 2 ]]; then
      echo "    [Stage 24C] Incrementally indexing all open-access + MIT OCW + personal books across BOTH R9700 GPUs (BF16, checkpointed)..."
      PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=0" conda run --no-capture-output -n lab-library-mcp         python -u "$LIB_ROOT/index_books.py" --shard 0/2         2>&1 | tee -a "$LIB_ROOT/logs/index_books_gpu0.log" &
      BK_PID0=$!
      PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=1" conda run --no-capture-output -n lab-library-mcp         python -u "$LIB_ROOT/index_books.py" --shard 1/2         2>&1 | tee -a "$LIB_ROOT/logs/index_books_gpu1.log" &
      BK_PID1=$!
      wait "$BK_PID0" || true
      wait "$BK_PID1" || true
    else
      echo "    [Stage 24C] Incrementally indexing all open-access + MIT OCW + personal books into Qdrant (scientific_books_library)..."
      PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_books.py"         | tee -a "$LIB_ROOT/logs/index_books.log" || true
    fi
  else
    echo "    [Stage 24C] Skipped (STAGE_24C_SYNC_AND_INDEX_BOOKS=0)"
  fi
fi

echo "=============================================================================="
echo ">>> Off-Grid Post-LLM & Formal Math Research Lab (v39) provisioning complete!"
echo ">>>   [Storage Profile] $STORAGE_PROFILE"
echo ">>>   [Active Root    ] $SSD_ROOT"
echo ">>>   [Data Tier      ] $DATA_ROOT (symlinked into $SSD_ROOT/{datasets,conferences,arxiv-domains,books,knowledge,caches,archives})"
echo ">>>   [GPU Backend    ] $GPU_VENDOR (${GPU_COUNT}x $GPU_NAME | index: $PYTORCH_WHEEL_INDEX)"
echo ">>> Next step: Run $SSD_ROOT/scripts/seal-airgap-offline.sh for your 48-hour"
echo ">>> simulated air-gap verification before physically disconnecting Ethernet."
echo "=============================================================================="
