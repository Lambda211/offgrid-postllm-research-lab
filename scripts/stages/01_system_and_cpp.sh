#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 1: CORE OS, FULL C/C++ TOOLCHAIN & NUMERICAL LIBRARIES, SOLVERS, DOCKER
# ==============================================================================
if [[ "$STAGE_SYSTEM_AND_CPP" -eq 1 ]]; then
  echo ">>> [Stage 1/25] Installing OS core, full C/C++/Fortran numerical stack, SMT solvers, LaTeX & Docker..."
  if enable_local_apt_mirror_if_present; then
    if [[ "$OFFLINE_ONLY" -eq 1 ]]; then
      sudo apt-get update -o Dir::Etc::sourcelist="/etc/apt/sources.list.d/99-offgrid-local-cache.list" -o Dir::Etc::sourceparts="-" -o APT::Get::List-Cleanup="0" || true
    else
      sudo apt-get update && sudo apt-get upgrade -y
    fi
  elif [[ "$OFFLINE_ONLY" -ne 1 ]]; then
    sudo apt-get update && sudo apt-get upgrade -y
  fi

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

  # 1C. Restore C++ numerical repos from HDD backup first; clone any missing from internet
  restore_from_backup "srv_lab/toolchains/cpp-libs" "$CPP_LIBS_DIR" "C++ Numerical/Geometry/HPC Repos" || true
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
  if [[ "$OFFLINE_ONLY" -ne 1 ]]; then
    for url in "${CPP_REPOS[@]}"; do
      name="$(basename "$url" .git)"
      [[ -d "$name" ]] || git clone --depth 1 --recurse-submodules --shallow-submodules "$url" "$name" || true
    done
  fi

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

  # Install uv & Pixi (try HDD home backup first, fall back to internet)
  if ! command -v uv >/dev/null 2>&1; then
    restore_tarball_from_backup "$SSD_BACKUP_DIR/home/local_bin.tar.zst" "$HOME/.local" "uv/uvx binaries" || true
  fi
  if ! command -v uv >/dev/null 2>&1 && [[ "$OFFLINE_ONLY" -ne 1 ]]; then
    curl -LsSf https://astral.sh/uv/install.sh | sh
  fi
  if ! command -v pixi >/dev/null 2>&1; then
    restore_tarball_from_backup "$SSD_BACKUP_DIR/home/pixi.tar.zst" "$HOME" "Pixi toolchain" || true
  fi
  if ! command -v pixi >/dev/null 2>&1 && [[ "$OFFLINE_ONLY" -ne 1 ]]; then
    curl -fsSL https://pixi.sh/install.sh | bash
  fi
fi

