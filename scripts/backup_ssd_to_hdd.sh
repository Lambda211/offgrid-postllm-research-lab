#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# OFF-GRID LAB SSD -> 12 TB HDD BACKUP SNAPSHOTTER (v42)
# Backs up every SSD-resident toolchain, model, Lean 4 vault, Qdrant DB, Conda
# env, VS Code/Kilo config, Docker image, and APT .deb cache onto the 12 TB HDD
# ($SSD_BACKUP_DIR, default /mnt/lab-hdd/lab-data/ssd_backup) using the most
# practical format per component:
#   - Fixed-path SSD trees (/srv/lab/{models,lean,library,toolchains,envs,agents,
#     curriculum,gamedev-workspace,scripts,workspace}): direct incremental rsync
#     (skips symlinks pointing to HDD -> zero duplication, instant restore!).
#   - Conda environments: relocatable conda-pack .tar.gz in $CACHE_ROOT/conda_packs/
#   - Home dotfiles (~/.julia, ~/.opam, ~/.vscode/extensions, ~/.config/kilo,
#     ~/.local/bin/{uv,uvx}, ~/.pixi): compressed tarballs in $SSD_BACKUP_DIR/home/
#   - APT .deb packages & Docker images: refreshed in $CACHE_ROOT/{apt,docker_tarballs}
#
# After an Ubuntu OS wipe/reinstall, re-running:
#   ./scripts/setup_offgrid_postllm_lab.sh --profile dual-drive --prefer-backup
# (or --offline-only for 100% air-gapped recovery) automatically restores from
# this HDD backup folder first, falling back to the internet only if missing!
# ==============================================================================

SSD_ROOT="${SSD_ROOT:-/srv/lab}"
HDD_MOUNT="${HDD_MOUNT:-/mnt/lab-hdd}"
DATA_ROOT="${DATA_ROOT:-$HDD_MOUNT/lab-data}"
CACHE_ROOT="${CACHE_ROOT:-$DATA_ROOT/caches}"
SSD_BACKUP_DIR="${SSD_BACKUP_DIR:-$DATA_ROOT/ssd_backup}"
ANACONDA_DIR="${ANACONDA_DIR:-$SSD_ROOT/anaconda3}"
DOCKER_IMAGES_DIR="${DOCKER_IMAGES_DIR:-$CACHE_ROOT/docker_tarballs}"

DRY_RUN=0
INCLUDE_MODELS=1
INCLUDE_WORKSPACE=1
INCLUDE_UE5=0
INCLUDE_CONDA_PACKS=1
INCLUDE_APT_DOCKER=1

show_usage() {
  cat << 'EOF'
Usage: ./scripts/backup_ssd_to_hdd.sh [OPTIONS]

Options:
  --backup-dir <DIR>   Destination folder on HDD (default: /mnt/lab-hdd/lab-data/ssd_backup)
  --ssd-root <DIR>     Source SSD lab root (default: /srv/lab)
  --dry-run            Preview what would be synced without writing files
  --no-models          Skip mirroring /srv/lab/models (~230 GB; useful if MODELS_ON_HDD=1)
  --no-workspace       Skip mirroring /srv/lab/workspace
  --include-ue5        Also mirror /srv/lab/unreal-engine (usually unnecessary if UE5 .zip is in caches/installers)
  --no-conda-packs     Skip refreshing conda-pack .tar.gz snapshots
  --no-apt-docker      Skip refreshing APT .deb cache & Docker .tar.zst snapshots
  -h, --help           Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --backup-dir)     SSD_BACKUP_DIR="${2:?Missing --backup-dir}"; shift 2 ;;
    --ssd-root)       SSD_ROOT="${2:?Missing --ssd-root}"; shift 2 ;;
    --dry-run)        DRY_RUN=1; shift ;;
    --no-models)      INCLUDE_MODELS=0; shift ;;
    --no-workspace)   INCLUDE_WORKSPACE=0; shift ;;
    --include-ue5)    INCLUDE_UE5=1; shift ;;
    --no-conda-packs) INCLUDE_CONDA_PACKS=0; shift ;;
    --no-apt-docker)  INCLUDE_APT_DOCKER=0; shift ;;
    -h|--help)        show_usage; exit 0 ;;
    *) echo "!!! Unknown argument: $1 (use --help)"; exit 1 ;;
  esac
done

# Auto-load HDD mount config if present
if [[ -f "$HDD_MOUNT/lab-data/.hdd-storage.conf" ]]; then
  # shellcheck disable=SC1090
  source "$HDD_MOUNT/lab-data/.hdd-storage.conf"
  CACHE_ROOT="$DATA_ROOT/caches"
  DOCKER_IMAGES_DIR="$CACHE_ROOT/docker_tarballs"
fi

if [[ ! -d "$DATA_ROOT" ]]; then
  echo "!!! ERROR: Bulk data root '$DATA_ROOT' does not exist. Is your 12 TB HDD mounted at $HDD_MOUNT?"
  exit 1
fi

RSYNC_FLAGS=(-aHAX --delete --info=progress2)
[[ "$DRY_RUN" -eq 1 ]] && RSYNC_FLAGS+=(--dry-run)

echo "=============================================================================="
echo ">>> Off-Grid Lab SSD -> HDD Backup Snapshot (v42)"
echo ">>>   Source SSD : $SSD_ROOT"
echo ">>>   Target HDD : $SSD_BACKUP_DIR"
echo ">>>   Dry Run    : $DRY_RUN"
echo "=============================================================================="

if [[ "$DRY_RUN" -eq 0 ]]; then
  mkdir -p "$SSD_BACKUP_DIR"/{home,srv_lab} "$CACHE_ROOT"/{apt,conda_packs,vsix,docker_tarballs,installers}
fi

sync_tree() {
  local src="$1" dst="$2" label="$3"
  shift 3
  if [[ ! -d "$src" || -L "$src" ]]; then
    echo "    [SKIP] $label ($src not a physical SSD directory)"
    return 0
  fi
  echo ">>> [Sync] $label: $src -> $dst"
  [[ "$DRY_RUN" -eq 0 ]] && mkdir -p "$dst"
  if command -v rsync >/dev/null 2>&1; then
    rsync "${RSYNC_FLAGS[@]}" "$@" "$src/" "$dst/"
  else
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "    [DRY-RUN/tar] Would copy $src -> $dst"
      return 0
    fi
    tar "$@" -cf - -C "$src" . | tar -xf - -C "$dst"
  fi
}

# 1. Pause lab-qdrant briefly while snapshotting /srv/lab/library so Qdrant WAL files are 100% consistent
QDRANT_WAS_RUNNING=0
restart_qdrant_if_needed() {
  if [[ "$QDRANT_WAS_RUNNING" -eq 1 && "$DRY_RUN" -eq 0 ]]; then
    echo ">>> Restarting lab-qdrant container..."
    docker start lab-qdrant >/dev/null 2>&1 || true
  fi
}
trap restart_qdrant_if_needed EXIT

if [[ "$DRY_RUN" -eq 0 ]] && command -v docker >/dev/null 2>&1; then
  if docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^lab-qdrant$'; then
    echo ">>> Pausing lab-qdrant briefly for crash-consistent Qdrant backup..."
    docker stop lab-qdrant >/dev/null 2>&1 || true
    QDRANT_WAS_RUNNING=1
  fi
fi

# 2. Mirror /srv/lab/library (Qdrant DB, index_state.sqlite, catalog, repos — exclude HDD symlinks)
sync_tree "$SSD_ROOT/library" "$SSD_BACKUP_DIR/srv_lab/library" "Qdrant Vector DB & Library State" \
  --exclude='pdfs' --exclude='latex_src' --exclude='logs/*.log'

# Restart Qdrant immediately once library snapshot finishes!
restart_qdrant_if_needed
QDRANT_WAS_RUNNING=0

# 3. Mirror Hot Models (skip if /srv/lab/models is already a symlink to HDD or --no-models)
if [[ "$INCLUDE_MODELS" -eq 1 ]]; then
  sync_tree "$SSD_ROOT/models" "$SSD_BACKUP_DIR/models" "Local GGUF Models & Embeddings"
fi

# 4. Mirror Lean 4 Stack (elan, Master Workspace, 21 Tier-1 prebuilt vaults incl. TauCeti, Loogle, LeanExplore)
sync_tree "$SSD_ROOT/lean" "$SSD_BACKUP_DIR/srv_lab/lean" "Lean 4 Stack & 21 Prebuilt Tier-1 Vaults" \
  --exclude='git-mirrors' --exclude='domain-vaults'

# 5. Mirror Toolchains (C++ libs, uv-python, Rust, Haskell, JS/TS+Three.js, Blender — exclude rust/vendor HDD symlink)
sync_tree "$SSD_ROOT/toolchains" "$SSD_BACKUP_DIR/srv_lab/toolchains" "Polyglot Toolchains (C++, Rust, Haskell, JS/TS, uv, Blender)" \
  --exclude='rust/vendor'

# 6. Mirror uv Virtualenvs, Research Agents, Curriculum Labs, GameDev Workspace & Helper Scripts
sync_tree "$SSD_ROOT/envs"              "$SSD_BACKUP_DIR/srv_lab/envs"              "uv Virtualenvs (ml-core, jax-core, MCPs)"
sync_tree "$SSD_ROOT/agents"            "$SSD_BACKUP_DIR/srv_lab/agents"            "Research Agent Repos & Custom MCP Servers"
sync_tree "$SSD_ROOT/curriculum"        "$SSD_BACKUP_DIR/srv_lab/curriculum"        "ICLR/NeurIPS Templates & 12 Mastery Labs"
sync_tree "$SSD_ROOT/gamedev-workspace" "$SSD_BACKUP_DIR/srv_lab/gamedev-workspace" "GameDev Workspace (Blender/UE5 MCPs)"
sync_tree "$SSD_ROOT/scripts"           "$SSD_BACKUP_DIR/srv_lab/scripts"           "Lab Launcher & Air-Gap Helper Scripts"

if [[ "$INCLUDE_WORKSPACE" -eq 1 ]]; then
  sync_tree "$SSD_ROOT/workspace" "$SSD_BACKUP_DIR/srv_lab/workspace" "Active Research Workspace & MLflow DB" \
    --exclude='logs/*.log'
fi

if [[ "$INCLUDE_UE5" -eq 1 ]]; then
  sync_tree "$SSD_ROOT/unreal-engine" "$SSD_BACKUP_DIR/srv_lab/unreal-engine" "Extracted Unreal Engine 5"
fi

# 7. Refresh Conda-Pack Tarballs (incl. lab-sagemath) onto HDD ($CACHE_ROOT/conda_packs/)
if [[ "$INCLUDE_CONDA_PACKS" -eq 1 && -x "$ANACONDA_DIR/bin/conda" ]]; then
  echo ">>> [Conda] Refreshing relocatable conda-pack snapshots -> $CACHE_ROOT/conda_packs/"
  if [[ "$DRY_RUN" -eq 0 ]]; then
    eval "$("$ANACONDA_DIR/bin/conda" shell.bash hook)"
    for env in lab-rocm-torch lab-lrm-rl lab-post-llm lab-scicomp lab-library-mcp lab-sagemath; do
      if conda env list | grep -q "^${env} "; then
        PACK_OUT="$CACHE_ROOT/conda_packs/${env}.tar.gz"
        echo "    Packing Conda env '$env' -> $PACK_OUT ..."
        conda pack -n "$env" -o "${PACK_OUT}.part" --ignore-missing-files --force && \
          mv -f "${PACK_OUT}.part" "$PACK_OUT" || rm -f "${PACK_OUT}.part"
      fi
    done
  else
    echo "    [DRY-RUN] Would refresh conda-pack tarballs for installed lab-* envs."
  fi
fi

# 8. Backup Home-Dir Toolchains & Dotfiles (~/.julia, ~/.opam, ~/.vscode/extensions, ~/.config/kilo, uv/pixi)
backup_home_dir() {
  local src="$1" out_tar="$2" label="$3"
  if [[ ! -d "$src" ]]; then
    return 0
  fi
  echo ">>> [Home] Backing up $label ($src -> $out_tar)..."
  if [[ "$DRY_RUN" -eq 0 ]]; then
    tar -cf - -C "$(dirname "$src")" "$(basename "$src")" | zstd -T0 -3 -q -o "${out_tar}.part"
    mv -f "${out_tar}.part" "$out_tar"
  fi
}

backup_home_dir "$HOME/.julia"       "$SSD_BACKUP_DIR/home/julia.tar.zst"       "Julia SciML Depot (~/.julia)"
backup_home_dir "$HOME/.juliaup"     "$SSD_BACKUP_DIR/home/juliaup.tar.zst"     "Juliaup Binaries (~/.juliaup)"
backup_home_dir "$HOME/.opam"        "$SSD_BACKUP_DIR/home/opam.tar.zst"        "OPAM / Zipperposition (~/.opam)"
backup_home_dir "$HOME/.pixi"        "$SSD_BACKUP_DIR/home/pixi.tar.zst"        "Pixi (~/.pixi)"
backup_home_dir "$HOME/.config/kilo" "$SSD_BACKUP_DIR/home/kilo_config.tar.zst" "Kilo Code Global Config"
backup_home_dir "$HOME/.lean_explore" "$SSD_BACKUP_DIR/home/lean_explore.tar.zst" "LeanExplore Local Cache (~/.lean_explore)"
if [[ -d "$HOME/.local/bin" ]]; then
  backup_home_dir "$HOME/.local/bin" "$SSD_BACKUP_DIR/home/local_bin.tar.zst"   "User Local Binaries (uv/uvx)"
fi
if [[ -f "$HOME/.config/Code/User/settings.json" && "$DRY_RUN" -eq 0 ]]; then
  cp -f "$HOME/.config/Code/User/settings.json" "$SSD_BACKUP_DIR/home/vscode_settings.json"
fi
if [[ -d "$HOME/.vscode/extensions" ]]; then
  echo ">>> [Home] Backing up VS Code Extensions -> $CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz"
  if [[ "$DRY_RUN" -eq 0 ]]; then
    tar -czf "$CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz.part" -C "$HOME/.vscode" extensions && \
      mv -f "$CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz.part" "$CACHE_ROOT/vsix/vscode-extensions-backup.tar.gz"
  fi
fi

# 9. Refresh Local APT .deb Mirror & Zstd Docker Image Tarballs on HDD
if [[ "$INCLUDE_APT_DOCKER" -eq 1 && "$DRY_RUN" -eq 0 ]]; then
  echo ">>> [APT] Archiving /var/cache/apt/archives/*.deb -> $CACHE_ROOT/apt/ & rebuilding Packages.gz..."
  cp -n /var/cache/apt/archives/*.deb "$CACHE_ROOT/apt/" 2>/dev/null || true
  if command -v dpkg-scanpackages >/dev/null 2>&1; then
    (cd "$CACHE_ROOT/apt" && dpkg-scanpackages . /dev/null 2>/dev/null | gzip -9c > Packages.gz) || true
  fi

  if command -v docker >/dev/null 2>&1; then
    echo ">>> [Docker] Ensuring all loaded lab Docker images are archived -> $DOCKER_IMAGES_DIR/"
    while read -r img; do
      [[ -n "$img" && "$img" != "<none>:<none>" ]] || continue
      safe_name="$(echo "$img" | tr '/:' '__')"
      out_zst="$DOCKER_IMAGES_DIR/${safe_name}.tar.zst"
      if [[ ! -f "$out_zst" ]]; then
        echo "    Saving $img -> $out_zst"
        docker save "$img" | zstd -T0 -q -o "${out_zst}.part" && mv -f "${out_zst}.part" "$out_zst" || rm -f "${out_zst}.part"
      fi
    done < <(docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null || true)
  fi
fi

# 10. Write Machine-Readable Manifest
if [[ "$DRY_RUN" -eq 0 ]]; then
  UBU_VER="$(lsb_release -ds 2>/dev/null || echo Ubuntu)"
  cat << EOF > "$SSD_BACKUP_DIR/backup_manifest.json"
{
  "backup_version": "v42",
  "created_at_utc": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "hostname": "$(hostname)",
  "ubuntu_release": "$UBU_VER",
  "ssd_root": "$SSD_ROOT",
  "data_root": "$DATA_ROOT",
  "ssd_backup_dir": "$SSD_BACKUP_DIR",
  "include_models": $INCLUDE_MODELS,
  "include_workspace": $INCLUDE_WORKSPACE,
  "include_ue5": $INCLUDE_UE5
}
EOF
  echo ""
  echo "=============================================================================="
  echo ">>> SSD -> HDD Backup Complete!"
  du -sh "$SSD_BACKUP_DIR" "$CACHE_ROOT/conda_packs" "$CACHE_ROOT/apt" "$DOCKER_IMAGES_DIR" 2>/dev/null || true
  echo ">>> To rebuild a wiped SSD directly from this HDD backup (offline-first):"
  echo "    ./scripts/setup_offgrid_postllm_lab.sh --profile dual-drive --prefer-backup"
  echo ">>> Or strictly air-gapped (never touch the internet):"
  echo "    ./scripts/setup_offgrid_postllm_lab.sh --profile dual-drive --offline-only"
  echo "=============================================================================="
fi
