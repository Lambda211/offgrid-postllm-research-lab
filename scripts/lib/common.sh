#!/usr/bin/env bash
# ==============================================================================
# Shared Library for Modular Off-Grid Post-LLM & Formal Math Research Lab (v43)
# Sourced by `scripts/setup_offgrid_postllm_lab.sh` and by any standalone stage
# script under `scripts/stages/`.
# ==============================================================================

if [[ -n "${_OFFGRID_COMMON_SOURCED:-}" ]]; then
  return 0
fi
_OFFGRID_COMMON_SOURCED=1

_COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export SCRIPT_DIR="$(cd "$_COMMON_DIR/.." && pwd)"
export REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export PYTHON_DIR="$REPO_ROOT/python"
export STAGES_DIR="$SCRIPT_DIR/stages"

# --- Parse Optional CLI Arguments ---
_CLI_PROFILE="${STORAGE_PROFILE:-}"
_CLI_GPU_VENDOR="${GPU_VENDOR:-}"
_CLI_HDD_MOUNT="${HDD_MOUNT:-}"
_CLI_DATA_ROOT="${DATA_ROOT:-}"
_CLI_SINGLE_ROOT="${SINGLE_DISK_ROOT:-}"
_CLI_BACKUP_DIR="${SSD_BACKUP_DIR:-}"
PREFER_BACKUP="${PREFER_BACKUP:-1}"
OFFLINE_ONLY="${OFFLINE_ONLY:-0}"
NON_INTERACTIVE="${NON_INTERACTIVE:-0}"

show_usage() {
  cat << 'USAGE_EOF'
Usage: ./setup_offgrid_postllm_lab.sh [OPTIONS]

Options:
  --profile <dual-drive|single-disk>  Select storage layout (default: interactive prompt; dual-drive)
  --gpu <auto|amd|nvidia|cpu>         Select GPU backend (default: auto; fallback: AMD Radeon AI PRO R9700)
  --single-root <DIR>                 Base directory for single-disk profile (default: /srv/lab)
  --hdd-mount <DIR>                   Secondary HDD mount for dual-drive profile (default: /mnt/lab-hdd)
  --backup-dir <DIR>                  HDD SSD-backup folder for offline-first restore (default: $DATA_ROOT/ssd_backup)
  --prefer-backup                     Restore from HDD backup before downloading online (default: enabled)
  --no-backup                         Ignore HDD backup folder and install fresh from internet
  --offline-only                      Strict air-gap recovery: NEVER fall back to internet if backup item is missing
  --non-interactive, -y               Skip interactive storage profile prompt (use default dual-drive)
  -h, --help                          Print this help message and exit

Environment overrides:
  STORAGE_PROFILE=dual-drive|single-disk
  GPU_VENDOR=auto|amd|nvidia|cpu
  AMD_GFX_TARGET=gfx1201              (auto-detected via rocminfo; default: gfx1201)
  PYTORCH_WHEEL_INDEX=<url>           (auto-selected: rocm7.2 for AMD, cu128 for NVIDIA)
  STAGE_*=0|1                         (enable/disable any of the 25 compartmentalized stages)
USAGE_EOF
}


offgrid_parse_args() {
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
    --backup-dir)
      _CLI_BACKUP_DIR="${2:?Missing value for --backup-dir}"
      shift 2
      ;;
    --prefer-backup)
      PREFER_BACKUP=1
      shift
      ;;
    --no-backup)
      PREFER_BACKUP=0
      shift
      ;;
    --offline-only)
      PREFER_BACKUP=1
      OFFLINE_ONLY=1
      shift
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

}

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
    export LLAMA_CMAKE_GPU_FLAGS="${LLAMA_CMAKE_GPU_FLAGS:--DGGML_HIP=ON -DGPU_TARGETS=$AMD_GFX_TARGET}"
    export PYTORCH_DOCKER_IMAGE="${PYTORCH_DOCKER_IMAGE:-rocm/pytorch:rocm10.2.0_ubuntu24.04_py3.12_pytorch_release_2.15.0}"
    export JULIA_GPU_PKG="AMDGPU"
  fi
}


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


# Helper to deploy a standalone Python file from $PYTHON_DIR into runtime destinations
install_python_asset() {
  local rel_src="$1"
  local dst_path="$2"
  local src_path="$PYTHON_DIR/$rel_src"
  if [[ ! -f "$src_path" ]]; then
    echo "!!! ERROR: Missing Python asset in repo: $src_path"
    exit 1
  fi
  mkdir -p "$(dirname "$dst_path")"
  if [[ "$(readlink -f "$src_path")" != "$(readlink -f "$dst_path" 2>/dev/null || echo "")" ]]; then
    cp "$src_path" "$dst_path"
  fi
  chmod +x "$dst_path"
}

offgrid_configure_storage_and_gpu() {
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


  detect_gpu_hardware
}

offgrid_init() {
  if [[ -n "${_OFFGRID_COMMON_LOADED:-}" ]]; then
    return 0
  fi

  offgrid_parse_args "$@"
  offgrid_configure_storage_and_gpu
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
export JOURNALS_DIR="$DATA_ROOT/journals_catalog"
export BOOKS_OPEN_ACCESS_DIR="$BOOKS_DIR/open_access"
export BOOKS_PERSONAL_DIR="$BOOKS_DIR/personal"
export PERSONAL_BOOKS_SRC="${PERSONAL_BOOKS_SRC:-}"        # Optional: source folder of your own books to rsync into $BOOKS_PERSONAL_DIR
export KNOWLEDGE_DIR="$DATA_ROOT/knowledge"
export ARCHIVE_DIR="$DATA_ROOT/archives"
export SSD_BACKUP_DIR="${_CLI_BACKUP_DIR:-$DATA_ROOT/ssd_backup}"
export PREFER_BACKUP="${PREFER_BACKUP:-1}"
export OFFLINE_ONLY="${OFFLINE_ONLY:-0}"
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
export OPENALEX_API_KEY="${OPENALEX_API_KEY:-}"            # Free OpenAlex API key ($1/day + cursor paging) for Stage 25
export CROSSREF_MAILTO="${CROSSREF_MAILTO:-}"              # Polite-pool email for OpenAlex/Crossref in Stage 25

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
STAGE_SCIENTIFIC_JOURNALS="${STAGE_SCIENTIFIC_JOURNALS:-1}"
# Stage 25 compartmentalized sub-toggles (171 Scientific Journals Volume-by-Volume OA/Paywalled Catalog + Local arXiv Dedup)
STAGE_25A_HARVEST_METADATA="${STAGE_25A_HARVEST_METADATA:-1}"         # Resolve 171 journals via OpenAlex/Crossref, dedup vs Stage 20 arXiv, export MD/CSV/INDEX.md
STAGE_25B_DOWNLOAD_OA_PDFS="${STAGE_25B_DOWNLOAD_OA_PDFS:-0}"         # 0=metadata+URLs+DOIs only (~0.6-3.3 GB); 1=also download unique non-arXiv OA PDFs
export JOURNALS_YEAR_MIN="${JOURNALS_YEAR_MIN:-}"                     # Default empty = ALL-TIME volume history (or set e.g. 2012 to slice)
export JOURNALS_YEAR_MAX="${JOURNALS_YEAR_MAX:-}"                     # Optional upper year bound
export JOURNALS_EXCLUDE_ALL_ARXIV="${JOURNALS_EXCLUDE_ALL_ARXIV:-0}"  # 1=pass --exclude-all-arxiv (OpenAlex server-side has_arxiv:false)
export JOURNALS_REQUIRE_ARXIV_DOWNLOADED="${JOURNALS_REQUIRE_ARXIV_DOWNLOADED:-0}" # 1=only skip duplicates whose Stage 20 PDF/LaTeX is already downloaded
export JOURNALS_PDF_WORKERS="${JOURNALS_PDF_WORKERS:-1}"              # Default 1 = strictly sequential (single worker); increase only for publisher/arXiv PDFs
export JOURNALS_HARVESTER_SCRIPT="${JOURNALS_HARVESTER_SCRIPT:-}"     # Optional override path to harvest_journals_catalog.py
export JOURNALS_CATALOG_JSON="${JOURNALS_CATALOG_JSON:-}"             # Optional override path to journals_list.json

UBUNTU_CODENAME="$(lsb_release -cs 2>/dev/null || echo noble)"
echo "=============================================================================="
echo ">>> Provisioning Dual-Drive Off-Grid Post-LLM Lab (v43 Modular) — Ubuntu $UBUNTU_CODENAME"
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
  "$JOURNALS_DIR" \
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
link_hdd "$JOURNALS_DIR"      "$SSD_ROOT/journals"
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

# ==============================================================================
# OFFLINE-FIRST / BACKUP-FIRST RESTORE HELPERS (v43 Modular)
# When PREFER_BACKUP=1 (default), each SSD stage checks $SSD_BACKUP_DIR and
# $CACHE_ROOT on the 12 TB HDD FIRST, falling back to the internet ONLY when an
# item is absent (unless OFFLINE_ONLY=1, which strictly skips internet fetches).
# ==============================================================================
backup_has_dir() {
  local sub="$1"
  local full="$SSD_BACKUP_DIR/$sub"
  [[ "$PREFER_BACKUP" -eq 1 && -d "$full" ]] && [[ -n "$(ls -A "$full" 2>/dev/null)" ]]
}

restore_from_backup() {
  local sub="$1" dst="$2" label="${3:-$1}"
  shift 3 2>/dev/null || shift 2
  local src_dir="$SSD_BACKUP_DIR/$sub"
  if [[ "$PREFER_BACKUP" -eq 1 && -d "$src_dir" ]] && [[ -n "$(ls -A "$src_dir" 2>/dev/null)" ]]; then
    echo "    [BACKUP-RESTORE] $label: $src_dir -> $dst"
    mkdir -p "$dst"
    if command -v rsync >/dev/null 2>&1; then
      rsync -aHAX --info=progress2 "$@" "$src_dir/" "$dst/"
    else
      tar "$@" -cf - -C "$src_dir" . | tar -xf - -C "$dst"
    fi
    return 0
  fi
  return 1
}

restore_tarball_from_backup() {
  local tar_path="$1" parent_dst="$2" label="${3:-$tar_path}"
  if [[ "$PREFER_BACKUP" -eq 1 && -f "$tar_path" ]]; then
    echo "    [BACKUP-RESTORE] $label: extracting $tar_path -> $parent_dst"
    mkdir -p "$parent_dst"
    if [[ "$tar_path" == *.tar.zst ]]; then
      zstd -dc "$tar_path" | tar -xf - -C "$parent_dst"
    else
      tar -xzf "$tar_path" -C "$parent_dst"
    fi
    return 0
  fi
  return 1
}

restore_conda_env_from_pack() {
  local env_name="$1"
  local pack_file="$CACHE_ROOT/conda_packs/${env_name}.tar.gz"
  local env_dir="$ANACONDA_DIR/envs/${env_name}"
  if [[ "$PREFER_BACKUP" -eq 1 && -f "$pack_file" && ! -f "$env_dir/.lab_ready" ]]; then
    echo "    [BACKUP-RESTORE] Unpacking Conda env '$env_name' from $pack_file -> $env_dir ..."
    mkdir -p "$env_dir"
    tar -xzf "$pack_file" -C "$env_dir"
    if [[ -x "$env_dir/bin/conda-unpack" ]]; then
      "$env_dir/bin/conda-unpack" || true
    fi
    touch "$env_dir/.lab_ready"
    return 0
  fi
  return 1
}

restore_docker_image_offline() {
  local img="$1"
  if docker image inspect "$img" >/dev/null 2>&1; then
    return 0
  fi
  local safe_name
  safe_name="$(echo "$img" | tr '/:' '__')"
  local zst_file="$DOCKER_IMAGES_DIR/${safe_name}.tar.zst"
  if [[ "$PREFER_BACKUP" -eq 1 && -f "$zst_file" ]]; then
    echo "    [BACKUP-RESTORE] Loading Docker image '$img' from $zst_file ..."
    zstd -dc "$zst_file" | docker load
    return 0
  fi
  if [[ "$OFFLINE_ONLY" -eq 1 ]]; then
    echo "    [OFFLINE-ONLY] Missing Docker tarball for '$img' ($zst_file); skipping docker pull."
    return 1
  fi
  return 1
}

enable_local_apt_mirror_if_present() {
  if [[ "$PREFER_BACKUP" -eq 1 && -f "$CACHE_ROOT/apt/Packages.gz" ]]; then
    echo "    [BACKUP-RESTORE] Registering local HDD APT mirror: file:$CACHE_ROOT/apt"
    echo "deb [trusted=yes] file:$CACHE_ROOT/apt ./" | sudo tee /etc/apt/sources.list.d/99-offgrid-local-cache.list >/dev/null
    return 0
  fi
  return 1
}

# Helper to guarantee loopback Qdrant server (127.0.0.1:6333) is active before indexing
# Eliminates single-process .lock errors when multiple VS Code / Kilo Code agents query Qdrant concurrently!
ensure_qdrant_running() {
  mkdir -p "$QDRANT_STORAGE_DIR"
  if curl -fsS "$QDRANT_URL/collections" >/dev/null 2>&1; then
    return 0
  fi
  if command -v docker >/dev/null 2>&1; then
    if ! restore_docker_image_offline "qdrant/qdrant:latest"; then
      if [[ "$OFFLINE_ONLY" -ne 1 ]]; then
        docker pull qdrant/qdrant:latest
      fi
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


  export _OFFGRID_COMMON_LOADED=1
}
