#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 5B: FULL RUST TOOLCHAIN (STABLE+NIGHTLY, MIRI, WASM/MUSL), SYSTEMS/INFRA/
#           BACKEND/ML CRATE VAULT (HDD VENDORED) & OFFLINE STARTER TEMPLATES
# ==============================================================================
if [[ "$STAGE_RUST_FULL" -eq 1 ]]; then
  echo ">>> [Stage 5B/25] Installing full Rust toolchain, CLIs, 4 templates & vendor vault (backup-first)..."
  _RUST_RESTORED=0
  if restore_from_backup "srv_lab/toolchains/cargo" "$CARGO_HOME" "Rust Cargo home" &&      restore_from_backup "srv_lab/toolchains/rustup" "$RUSTUP_HOME" "Rustup toolchains (stable+nightly)"; then
    restore_from_backup "srv_lab/toolchains/rust" "$RUST_ROOT" "Rust templates & repos" --exclude='vendor' || true
    link_hdd "$RUST_VENDOR_DIR" "$RUST_ROOT/vendor"
    _RUST_RESTORED=1
  fi
  export CARGO_NET_OFFLINE=false

  # 5B.1 Ensure native linkers, protoc (gRPC/tonic), libclang (bindgen), musl & audio/udev dev headers exist
  for rust_sys_pkg in mold protobuf-compiler libprotobuf-dev musl-tools libclang-dev libudev-dev libasound2-dev pkg-config; do
    if ! dpkg -s "$rust_sys_pkg" >/dev/null 2>&1; then
      sudo apt-get install -y "$rust_sys_pkg" 2>/dev/null || echo "    [INFO] Optional Rust system pkg skipped: $rust_sys_pkg"
    fi
  done

  if [[ "$_RUST_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then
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

  fi # end online Rust install fallback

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

