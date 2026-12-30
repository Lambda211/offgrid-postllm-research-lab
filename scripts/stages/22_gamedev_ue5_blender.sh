#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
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
    echo "    [Stage 22A] Installing Blender 5.2 LTS & offline mcp-for-blender connector (backup-first)..."
    mkdir -p "$BLENDER_DIR" "$CACHE_ROOT/installers/blender"
    restore_from_backup "srv_lab/toolchains/blender" "$BLENDER_DIR" "Blender 5.2 LTS" || true
    if [[ ! -x "$BLENDER_DIR/blender" && "$PREFER_BACKUP" -eq 1 ]]; then
      CACHED_BLENDER_TAR="$(ls -1 "$CACHE_ROOT/installers/blender/"blender-*-linux-x64.tar.xz 2>/dev/null | sort -V | tail -n 1 || true)"
      if [[ -n "$CACHED_BLENDER_TAR" ]]; then
        echo "    [BACKUP-RESTORE] Extracting cached Blender tarball: $CACHED_BLENDER_TAR -> $BLENDER_DIR"
        tar -xf "$CACHED_BLENDER_TAR" -C "$BLENDER_DIR" --strip-components=1
        ln -sfn "$BLENDER_DIR/blender" "$TOOLCHAINS_ROOT/bin/blender"
      fi
    fi

    if [[ ! -x "$BLENDER_DIR/blender" && "$OFFLINE_ONLY" -ne 1 ]]; then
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

    # Install `mcp-for-blender` (backup-first from HDD)
    if ! restore_from_backup "srv_lab/envs/gamedev-mcp" "$SSD_ROOT/envs/gamedev-mcp" "uv env: gamedev-mcp"; then
      if [[ "$OFFLINE_ONLY" -ne 1 ]]; then
        [[ -d "$SSD_ROOT/envs/gamedev-mcp" ]] || uv venv "$SSD_ROOT/envs/gamedev-mcp" --python 3.12
        uv pip install --python "$SSD_ROOT/envs/gamedev-mcp/bin/python" mcp-for-blender || \
          uv pip install --python "$SSD_ROOT/envs/gamedev-mcp/bin/python" blender-mcp || true
      fi
    fi

    cd "$SSD_ROOT/agents/repos"
    if [[ ! -d mcp-for-blender && "$OFFLINE_ONLY" -ne 1 ]]; then
      git clone --depth 1 https://github.com/ahujasid/mcp-for-blender.git || true
    fi

    # Auto-install the Blender addon into local Blender user config
    "$SSD_ROOT/envs/gamedev-mcp/bin/mcp-for-blender" install-addon || \
      "$SSD_ROOT/envs/gamedev-mcp/bin/python" -m blender_mcp install-addon || \
      echo "      [INFO] Run '$SSD_ROOT/envs/gamedev-mcp/bin/mcp-for-blender install-addon' after first Blender launch."

    # Helper script: auto-enables MCP for Blender addon + starts socket server on 127.0.0.1:9876
    install_python_asset "tools/enable_blender_mcp.py" "$SSD_ROOT/scripts/enable_blender_mcp.py"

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

