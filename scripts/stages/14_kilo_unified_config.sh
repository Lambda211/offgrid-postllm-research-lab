#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 14: UNIFIED KILO CODE CONFIG, 5 CUSTOM MODES, AGENTS.MD & AIR-GAP SEAL
# ==============================================================================
if [[ "$STAGE_KILO_UNIFIED_CONFIG" -eq 1 ]]; then
  echo ">>> [Stage 14/20] Writing unified Kilo Code config (all 7 local MCPs + 5 modes) & air-gap seal..."

  # Install patched Live Trace & Deterministic Tool-ID Proxy (:8081 -> :8080) + MCP audit suite
  install_python_asset "mcp_servers/llm_trace_proxy.py" "$SSD_ROOT/agents/mcp_servers/llm_trace_proxy.py"
  install_python_asset "tools/verify_research_mcp_smoke.py" "$SSD_ROOT/scripts/verify_research_mcp_smoke.py"
  install_python_asset "tools/test_all_mcps_verbose.py" "$SSD_ROOT/scripts/test_all_mcps_verbose.py"

  cat << EOF > "$SSD_ROOT/scripts/watch-agent-live.sh"
#!/usr/bin/env bash
set -euo pipefail
# Launches the live color-coded reasoning/tool-call trace proxy (:8081 -> :8080)
# with deterministic 9-char Mistral/NemoChonk tool-ID normalization (strict9 by default)
# and streams MCP tool activity + Qdrant hits in real time.
# In Kilo Code, pick provider 'local-llama-traced' to route through :8081!
# Toggle sanitizer off for A/B debugging: NEMOCHONK_TOOL_ID_MODE=off ./watch-agent-live.sh
export NEMOCHONK_TOOL_ID_MODE="\${NEMOCHONK_TOOL_ID_MODE:-strict9}"
mkdir -p "$SSD_ROOT/workspace/logs" "$ARCHIVE_DIR/rollouts"
touch "$SSD_ROOT/workspace/logs/mcp_activity.log"

echo ">>> Streaming MCP activity log ($SSD_ROOT/workspace/logs/mcp_activity.log) in background..."
tail -n 0 -f "$SSD_ROOT/workspace/logs/mcp_activity.log" &
TAIL_PID=\$!
trap 'kill "\$TAIL_PID" 2>/dev/null || true' EXIT

echo ">>> Starting Live Agent Trace & Tool-ID Proxy (http://127.0.0.1:8081/v1 -> :8080 | mode=\$NEMOCHONK_TOOL_ID_MODE)..."
ARCHIVE_DIR="$ARCHIVE_DIR" PYTHONUNBUFFERED=1 "$SSD_ROOT/envs/agents/bin/python" -u "$SSD_ROOT/agents/mcp_servers/llm_trace_proxy.py"
EOF
  chmod +x "$SSD_ROOT/scripts/watch-agent-live.sh"

  REPL_BIN="$LEAN_ROOT/master-workspace/.lake/packages/REPL/.lake/build/bin/repl"
  [[ -x "$REPL_BIN" ]] || REPL_BIN="$LEAN_ROOT/master-workspace/.lake/packages/repl/.lake/build/bin/repl"
  NODE_BIN="$(command -v node 2>/dev/null || echo /usr/bin/node)"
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
        "JOURNALS_DIR": "$JOURNALS_DIR",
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
      "command": ["$NODE_BIN", "$NPM_CONFIG_PREFIX/bin/mcp-server-memory"],
      "environment": {
        "MEMORY_FILE_PATH": "$SSD_ROOT/workspace/kilo_memory.json"
      },
      "enabled": true,
      "timeout": 15000
    },
    "sequential-thinking": {
      "type": "local",
      "command": ["$NODE_BIN", "$NPM_CONFIG_PREFIX/bin/mcp-server-sequential-thinking"],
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
      "command": ["$SSD_ROOT/envs/lean-explore-mcp/bin/lean-explore", "mcp", "serve", "--backend", "local"],
      "environment": {
        "HF_HOME": "$HF_HOME",
        "HF_HUB_OFFLINE": "1"
      },
      "enabled": true,
      "timeout": 45000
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
      "command": "$SSD_ROOT/envs/lean-explore-mcp/bin/lean-explore",
      "args": ["mcp", "serve", "--backend", "local"],
      "env": {
        "HF_HOME": "$HF_HOME",
        "HF_HUB_OFFLINE": "1"
      }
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
      "command": "$SSD_ROOT/envs/lean-explore-mcp/bin/lean-explore",
      "args": ["mcp", "serve", "--backend", "local"],
      "env": {
        "HF_HOME": "$HF_HOME",
        "HF_HUB_OFFLINE": "1"
      }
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
      "command": ["$SSD_ROOT/envs/agents/bin/mcp-server-motherduck", "--db-path", ":memory:", "--read-write", "--query-timeout", "30"],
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
      "command": ["$SSD_ROOT/envs/sqlite-mcp/bin/mcp-server-sqlite", "--db-path", "$SSD_ROOT/workspace/mlflow.db"],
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
      "args": ["--db-path", ":memory:", "--read-write", "--query-timeout", "30"]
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
      "command": "$SSD_ROOT/envs/sqlite-mcp/bin/mcp-server-sqlite",
      "args": ["--db-path", "$SSD_ROOT/workspace/mlflow.db"]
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
      "args": ["--db-path", ":memory:", "--read-write", "--query-timeout", "30"]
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
        "JOURNALS_DIR": "$JOURNALS_DIR",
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
"$ANACONDA_DIR/envs/lab-library-mcp/bin/python" "$SSD_ROOT/scripts/verify_research_mcp_smoke.py"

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
  - **Python:** Anaconda3 (\`$ANACONDA_DIR\`) envs \`lab-rocm-torch\`, \`lab-lrm-rl\`, \`lab-post-llm\`, \`lab-scicomp\`, \`lab-library-mcp\` (offline HDD channel: \`$CONDA_LOCAL_CHANNEL\`); plus \`uv\` runtimes (3.11/3.12/3.13) and envs \`ml-core\`, \`jax-core\`, \`agents\`, \`lean-mcp\`, \`lean-explore-mcp\` with offline HDD wheelhouse \`$CACHE_ROOT/wheels\`.
  - **Haskell:** GHCup, GHC, Cabal, Stack, HLS under \`$HASKELL_ROOT\` (\`CABAL_DIR=$CABAL_DIR\`). Pre-built numerical & algorithmic sandbox at \`$HASKELL_ROOT/num-workspace\` (92 core packages: \`vector-algorithms\`, \`psqueues\`, \`pqueue\`, \`heaps\`, \`fingertree\`, \`bitvec\`, \`equivalence\`, \`fgl\`, \`algebraic-graphs\`, \`search-algorithms\`, \`MemoTrie\`, \`recursion-schemes\`, \`microlens-platform\`, categorical \`comonad\`/\`free\`/\`kan-extensions\`/\`profunctors\`, \`massiv\`, \`hmatrix\`/\`gsl\`/\`special\`, \`linear\`, \`ad\`, \`log-domain\`, \`intervals\`, \`ieee754\`, \`erf\`, \`math-functions\`, \`integration\`, \`arithmoi\`, \`primes\`, \`exact-combinatorics\`, \`statistics\`, \`mwc-random\`, \`sbv\`, \`QuickCheck\`/\`hedgehog\`/\`tasty\`/\`criterion\`/\`weigh\`, GPU/Viz \`OpenGL\`/\`OpenGLRaw\`/\`gl\`/\`GLUT\`/\`GLFW-b\`/\`sdl2\`/\`JuicyPixels\`/\`colour\`, TUI/Plotting \`brick\`/\`vty\`/\`granite\`/\`gnuplot\`/\`matplotlib\`, Web \`warp\`/\`wai\`/\`websockets\`/\`scotty\`/\`lucid2\`/\`blaze-html\`) + 58 extended Hackage packages (incl. \`h-raylib\`, \`sdl2-gfx\`/\`ttf\`/\`image\`) (incl. \`inline-c-cpp\`, \`horde-ad\`, \`dear-imgui\` 3.0 + \`implot\`/\`imnodes\`, \`vulkan\`, \`gloss\`, \`diagrams-*\`, \`Chart-cairo\`, \`reanimate\`, \`monomer\`, \`gi-gtk\`, \`hyperbole\`, \`threepenny-gui\`, \`servant-server\`, \`miso\`) + 13 source repos in \`$HASKELL_ROOT/repos\`. Always pass \`--offline\` to Cabal; spawn new numerical projects with \`$SSD_ROOT/scripts/new-offline-haskell-project.sh\` and real-time OpenGL 3.3 Core GPU visualizers with \`$SSD_ROOT/scripts/new-offline-haskell-gl-app.sh\` (verify offline via \`$SSD_ROOT/scripts/verify-haskell-viz.sh\`).
  - **Rust (Full Systems, Infra, Backend, Numerical & GPU Stack):** \`rustup\` (\`stable\` + \`nightly\` w/ \`rust-src\`, \`rust-analyzer\`, \`clippy\`, \`rustfmt\`, \`miri\`, \`llvm-tools-preview\`, \`rust-docs\`, targets \`wasm32-unknown-unknown\`, \`wasm32-wasip2\`, \`x86_64-unknown-linux-musl\`), fast \`mold\` linker, \`cargo-nextest\`, \`bacon\`, \`sccache\`, \`cargo-expand\`, \`cargo-show-asm\`, \`flamegraph\`, \`cargo-llvm-cov\`, \`cargo-deny\`, \`cargo-audit\`, \`just\`, \`hyperfine\`, \`bindgen\`, \`cbindgen\`, \`sqlx-cli\`, \`wasm-pack\`. Unified offline crate vendor vault on HDD at \`$RUST_VENDOR_DIR\` (symlinked at \`$RUST_ROOT/vendor\`) covering 4 conflict-free templates (\`num-viz\`: \`faer\`/\`nalgebra\`/\`ndarray\`/\`petgraph\`/\`arrow\`/\`parquet\`/\`wgpu\`/\`egui\`/\`egui_plot\`/\`ratatui\`; \`backend-infra\`: \`tokio\`/\`axum\`/\`tonic\`/\`hyper\`/\`tower\`/\`quinn\`/\`sqlx\`/\`tracing\`/\`metrics\`/\`opentelemetry\`/\`jsonwebtoken\`/\`argon2\`/\`blake3\`; \`systems-lowlevel\`: \`io-uring\`/\`nix\`/\`memmap2\`/\`zerocopy\`/\`rkyv\`/\`redb\`/\`fjall\`/\`rusqlite\`/\`crossbeam\`/\`dashmap\`/\`pyo3\`/\`cxx\`/\`wasmtime\`/\`loom\`; \`ml-rust\`: \`burn\`/\`candle-*\`/\`tokenizers\`/\`safetensors\`) + 12 reference repos in \`$RUST_ROOT/repos\`. Spawn offline projects with \`$SSD_ROOT/scripts/new-offline-rust-project.sh <template> <dir>\` and verify via \`$SSD_ROOT/scripts/verify-rust-stack.sh\`.
  - **JavaScript / TypeScript & Three.js 2D/3D Lab:** Node.js $NODE_MAJOR LTS, \`pnpm\` (offline store on HDD: \`$PNPM_STORE_DIR\`), TypeScript, Vite, Biome, Vitest, Three.js (WebGPU/TSL + WebGL), React 19, React Three Fiber v9, Drei v10, Rapier3D, Postprocessing, Leva, Tweakpane, D3, Plotly, uPlot, h5wasm, Apache Arrow, and local Draco/KTX2 decoders. Spawn new offline 3D visualization labs with \`$SSD_ROOT/scripts/new-offline-threejs-lab.sh\`.
- Local Research Library, 5-Yr ICLR/NeurIPS & 15-Yr 36-Category arXiv Vault: 39 curated LLM/LRM papers + full-history ~56.5K NeurIPS (1987–2026) & ICLR (2013–2026) papers & repos (\`$CONFERENCES_DIR\`) + ~1.01M–1.25M 15-year arXiv papers (2012–2026) across C*-Algebras/Operator Algebras/AQFT, Operads/Rings/Rep Theory/TQFT, Topos & Model Theory, Measure & Spectral Theory, QFT/QM, Materials Science & Inverse Design, Algebraic/Differential/Information/Symplectic/Complex/Metric Geometry, Topology/Quantum/Algebraic Topology, Number Theory, Signal Processing, Probability/Stochastic Processes, Statistics, Real/Complex/Functional/Numerical/Harmonic/Semiclassical Analysis, Hamiltonian Mechanics, Homotopy/HoTT, Optimization & Logic (\`$ARXIV_DOMAINS_DIR\`), plus Stacks/nLab/Lurie/HoTT/FLT/hilbert6/Topos/ModelTheory/Operads/TensorCategories/Topology/SP/Prob/Stats/Geometry/Materials codebases, all searchable via \`local-research-library\` MCP (\`search_papers\`, \`search_conferences\`, \`search_arxiv_domains\`, \`read_arxiv_latex\`, \`read_paper_pdf\`, \`search_books\`, \`list_books\`, \`read_book_pages\`). Full MIT OpenCourseWare archive (all ~2,588 courses, no video, in \`$BOOKS_OPEN_ACCESS_DIR/06_mit_ocw\`) and personal books dropped in \`$BOOKS_PERSONAL_DIR\` (\`/srv/lab/books/personal\`) are indexed incrementally into Qdrant (\`scientific_books_library\`) via \`$SSD_ROOT/scripts/index-personal-books.sh\`. The 171-journal volume-by-volume Open-Access & paywalled DOI catalog (deduplicated against Stage 20 arXiv) lives in \`$JOURNALS_DIR\` (symlinked at \`/srv/lab/journals\`, managed via \`$SSD_ROOT/scripts/harvest-journals.sh\`).
- Lean 4 Formal Lab: Master workspace at \`$LEAN_ROOT/master-workspace\` (\`ELAN_HOME=$ELAN_HOME\`). 21 Tier-1 prebuilt Lean 4 vaults (including \`cslib\`, \`leancert\`, \`duper\`, \`lean-smt\`, \`TauCeti\`, \`physlib\`, \`hilbert6\`, \`optlib\`, \`Stat-Lean\`, \`lean-stat-learning-theory\`, \`differential-geometry\`, \`brownian-motion\`, \`carleson\`, \`Foundation\`) live on SSD at \`$LEAN_ROOT/libraries\`; 37 Tier-2 domain Lean 4 vaults (including \`TauCetiRoadmap\` specs & \`TauCetiReview\` adversarial review rubrics) live on HDD at \`$LEAN_DOMAIN_VAULTS_HDD\` (symlinked at \`$LEAN_ROOT/domain-vaults\`); \`TauCeti\` is pinned to audited tag \`$TAUCETI_TAG\` with its trusted prebuilt \`.olean\` cache (spawn downstream offline Tau Ceti projects via \`$SSD_ROOT/scripts/new-offline-tauceti-project.sh\`, importing specific \`TauCeti.<Area>.<Module>\` files without a separate \`require mathlib\`); ALL Lean 4 repos are semantically indexed into Qdrant (\`lean4_formal_vault\`) and searchable via \`local-research-library\` MCP (\`search_lean_vault\`, \`list_lean_vaults\`).
- Scientific Rigor: Never edit \`eval/\` or \`prepare.py\` benchmark harnesses. Every architectural claim requires an ablation against a matched-FLOPs transformer or SSM baseline.
- Experiment Tracking: Log every run to local MLflow (\`MLFLOW_TRACKING_URI=sqlite:////$SSD_ROOT/workspace/mlflow.db\`, artifact root on HDD \`$ARCHIVE_DIR/experiments\`).
EOF
  cp "$SSD_ROOT/workspace/AGENTS.md" "$LEAN_ROOT/master-workspace/AGENTS.md"
  if [[ -d "$LEAN_ROOT/libraries/TauCeti" ]]; then
    cp "$SSD_ROOT/agents/configs/.kilocodemodes" "$LEAN_ROOT/libraries/TauCeti/.kilocodemodes"
    cp "$SSD_ROOT/workspace/AGENTS.md" "$LEAN_ROOT/libraries/TauCeti/AGENTS.md"
  fi

  # Sync SSD -> HDD Disaster Backup Helper into $SSD_ROOT/scripts/
  if [[ -f "$SCRIPT_DIR/backup_ssd_to_hdd.sh" ]]; then
    cp "$SCRIPT_DIR/backup_ssd_to_hdd.sh" "$SSD_ROOT/scripts/backup-ssd-to-hdd.sh"
    chmod +x "$SSD_ROOT/scripts/backup-ssd-to-hdd.sh"
  fi
  # Optionally restore prior active workspace (code + mlflow.db) from HDD backup if workspace is empty
  if [[ "$PREFER_BACKUP" -eq 1 && -d "$SSD_BACKUP_DIR/srv_lab/workspace" && ! -f "$SSD_ROOT/workspace/mlflow.db" ]]; then
    restore_from_backup "srv_lab/workspace" "$SSD_ROOT/workspace" "Prior Research Workspace & MLflow DB" || true
  fi

  # Ensure ML workspace is an initialized Git repository for the `git-repo` MCP (`mcp-server-git`)
  if command -v git >/dev/null 2>&1; then
    if [[ ! -d "$SSD_ROOT/workspace/.git" ]]; then
      echo "    Initializing Git repository in $SSD_ROOT/workspace for git-repo MCP..."
      git -C "$SSD_ROOT/workspace" init
    fi
    touch "$SSD_ROOT/workspace/.gitignore"
    if [[ -s "$SSD_ROOT/workspace/.gitignore" && -n "$(tail -c1 "$SSD_ROOT/workspace/.gitignore")" ]]; then
      printf '\n' >> "$SSD_ROOT/workspace/.gitignore"
    fi
    for _gi in "mlflow.db*" "mlflow.log" "logs/" "kilo_memory.json" "__pycache__/" "*.pyc" ".venv/"; do
      grep -qxF "$_gi" "$SSD_ROOT/workspace/.gitignore" || printf '%s\n' "$_gi" >> "$SSD_ROOT/workspace/.gitignore"
    done
    if ! git -C "$SSD_ROOT/workspace" rev-parse --verify HEAD >/dev/null 2>&1; then
      git -C "$SSD_ROOT/workspace" add .gitignore
      [[ -f "$SSD_ROOT/workspace/AGENTS.md" ]] && git -C "$SSD_ROOT/workspace" add AGENTS.md
      git -C "$SSD_ROOT/workspace" -c user.name="Off-Grid Lab" -c user.email="lab@localhost" \
        commit -m "chore: initialize workspace repository" >/dev/null || true
    fi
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
JOURNALS_DIR=$JOURNALS_DIR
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
export JOURNALS_DIR="$JOURNALS_DIR"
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

