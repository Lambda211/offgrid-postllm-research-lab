#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 9: LOCAL GGUF MODELS (HOT TIER SSD BY DEFAULT FOR FAST VRAM LOADING)
# ==============================================================================
if [[ "$STAGE_LOCAL_MODELS" -eq 1 ]]; then
  echo ">>> [Stage 9/25] Restoring or downloading GGUF agent models -> $MODELS_DIR (backup-first)..."
  _MODELS_RESTORED=0
  if [[ "$MODELS_ON_HDD" -ne 1 ]]; then
    restore_from_backup "models" "$MODELS_DIR" "Local GGUF Models & Embeddings (~230 GB)" && _MODELS_RESTORED=1 || true
  fi
  if [[ "$_MODELS_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then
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
  fi # end online model download fallback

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

