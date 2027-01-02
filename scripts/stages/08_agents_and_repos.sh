#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 8: AUTONOMOUS RESEARCH AGENTS, KILO CODE CLI, & LAB TELEMETRY MCP (SSD)
# ==============================================================================
if [[ "$STAGE_AGENTS_AND_REPOS" -eq 1 ]]; then
  echo ">>> [Stage 8/25] Installing Kilo Code CLI, Research Agents, MCP servers, & scripts (backup-first)..."
  _AGENTS_RESTORED=0
  if restore_from_backup "srv_lab/envs/agents" "$SSD_ROOT/envs/agents" "uv env: agents" &&      restore_from_backup "srv_lab/agents/repos" "$SSD_ROOT/agents/repos" "Agent & llama.cpp repos"; then
    restore_from_backup "srv_lab/envs/serena-mcp" "$SSD_ROOT/envs/serena-mcp" "uv env: serena-mcp" || true
    restore_from_backup "srv_lab/envs/mlflow-mcp" "$SSD_ROOT/envs/mlflow-mcp" "uv env: mlflow-mcp" || true
    restore_from_backup "srv_lab/envs/jupyter-mcp" "$SSD_ROOT/envs/jupyter-mcp" "uv env: jupyter-mcp" || true
    restore_from_backup "srv_lab/envs/sqlite-mcp" "$SSD_ROOT/envs/sqlite-mcp" "uv env: sqlite-mcp" || true
    restore_from_backup "srv_lab/toolchains/uv-tools" "$UV_TOOL_DIR" "uv tools (fortls)" || true
    restore_from_backup "srv_lab/toolchains/bin" "$TOOLCHAINS_ROOT/bin" "Toolchain binaries" || true
    _AGENTS_RESTORED=1
  fi
  if [[ "$_AGENTS_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then

  mkdir -p "$NPM_CONFIG_PREFIX/bin"
  for mcp_npm_pkg in     @kilocode/cli     @modelcontextprotocol/server-filesystem     @modelcontextprotocol/server-memory     @modelcontextprotocol/server-sequential-thinking; do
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

  # Isolated Jupyter MCP Server (datalayer/jupyter-mcp-server — uses MCP SDK v2; httpx is imported lazily)
  [[ -d "$SSD_ROOT/envs/jupyter-mcp" ]] || uv venv "$SSD_ROOT/envs/jupyter-mcp" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/jupyter-mcp/bin/python" jupyter-mcp-server httpx || true

  # Isolated SQLite MCP Server (PyPI mcp-server-sqlite — isolated from agents venv MCP SDK)
  [[ -d "$SSD_ROOT/envs/sqlite-mcp" ]] || uv venv "$SSD_ROOT/envs/sqlite-mcp" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/sqlite-mcp/bin/python" mcp-server-sqlite || true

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

  fi # end online Agents/MCP install fallback

  install_python_asset "mcp_servers/lab_tools_mcp.py" "$SSD_ROOT/agents/mcp_servers/lab_tools_mcp.py"

  # Custom Offline Docs MCP Server: queries local Kiwix-Serve (8088) & DevDocs (9292)
  install_python_asset "mcp_servers/local_docs_mcp.py" "$SSD_ROOT/agents/mcp_servers/local_docs_mcp.py"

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
    -DCMAKE_BUILD_TYPE=Release
elif [[ "\$GPU_VENDOR" == "amd" ]]; then
  BUILD_DIR="build-rocm"
  HIPCXX="\$(hipconfig -l)/clang" HIP_PATH="\$(hipconfig -R)" \\
  cmake -S . -B "\$BUILD_DIR" \\
    -DGGML_HIP=ON \\
    -DGPU_TARGETS="\${AMD_GFX_TARGET:-gfx1201}" \\
    -DCMAKE_BUILD_TYPE=Release
else
  BUILD_DIR="build-cpu"
  cmake -S . -B "\$BUILD_DIR" \\
    -DCMAKE_BUILD_TYPE=Release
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

