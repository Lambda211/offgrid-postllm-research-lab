#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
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

