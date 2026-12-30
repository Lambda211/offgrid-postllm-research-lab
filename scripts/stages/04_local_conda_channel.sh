#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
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

