#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 7: FULL JS/TS TOOLCHAIN + THREE.JS 2D/3D VISUALIZATION LAB STACK
# ==============================================================================
if [[ "$STAGE_JS_TS_THREEJS" -eq 1 ]]; then
  echo ">>> [Stage 7/25] Installing JS/TS toolchain (pnpm, TS, Biome, Vite) & Three.js lab (backup-first)..."
  TPL_DIR="$JS_TS_ROOT/threejs-lab-template"
  _JS_RESTORED=0
  restore_from_backup "srv_lab/toolchains/js-ts" "$JS_TS_ROOT" "JS/TS + pnpm + Three.js Lab Template" && _JS_RESTORED=1 || true
  if [[ "$_JS_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then

  # 7A. Verify Node.js/npm & install pnpm + JS/TS CLIs into user-owned $NPM_CONFIG_PREFIX (no sudo timeout!)
  if ! command -v node >/dev/null 2>&1 || ! command -v npm >/dev/null 2>&1; then
    echo "    Node.js/npm not found; installing Node.js ${NODE_MAJOR} LTS..."
    curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | sudo -E bash -
    sudo apt-get install -y nodejs
  fi
  mkdir -p "$NPM_CONFIG_PREFIX/bin" "$PNPM_HOME"

  # Install pnpm by itself first (never bundled with other CLIs; falls back to corepack / standalone installer)
  if ! command -v pnpm >/dev/null 2>&1; then
    npm install -g pnpm ||       (command -v corepack >/dev/null 2>&1 && corepack enable --install-directory "$PNPM_HOME" pnpm) ||       curl -fsSL https://get.pnpm.io/install.sh | ENV=/dev/null SHELL="$(command -v bash)" PNPM_HOME="$PNPM_HOME" sh -
    hash -r
  fi
  if ! command -v pnpm >/dev/null 2>&1; then
    echo "!!! ERROR: pnpm installation failed. Check 'node -v', 'npm -v', and network access."
    exit 1
  fi
  echo "    [OK] pnpm $(pnpm --version) installed at $(command -v pnpm)"

  # Install remaining global JS/TS & 3D CLIs individually so one optional package never aborts the rest
  for js_pkg in typescript tsx @biomejs/biome vite @react-three/gltfjsx http-server; do
    npm install -g "$js_pkg" || echo "    [WARN] Optional JS CLI failed/skipped: $js_pkg"
  done

  # Point pnpm's content-addressable store strictly to the 12 TB HDD
  pnpm config set store-dir "$PNPM_STORE_DIR" --global || true

  # 7B. Clone Three.js official repo locally (gives offline docs, TSL/WebGPU examples,
  #     and local Draco / KTX2 / Basis Universal WASM decoders without external CDNs!)
  cd "$JS_TS_ROOT"
  [[ -d three.js ]] || git clone --depth 1 https://github.com/mrdoob/three.js.git || true

  # 7C. Build Pre-Cached Offline Three.js + React 19 + R3F + Scientific 2D/3D Lab Template
  TPL_DIR="$JS_TS_ROOT/threejs-lab-template"
  mkdir -p "$TPL_DIR/src" "$TPL_DIR/public/decoders"

  cat << 'EOF' > "$TPL_DIR/package.json"
{
  "name": "offgrid-threejs-lab",
  "private": true,
  "version": "0.1.0",
  "type": "module",
  "scripts": {
    "dev": "vite --host 127.0.0.1 --port 5173",
    "build": "tsc -b && vite build",
    "preview": "vite preview --host 127.0.0.1 --port 4173",
    "test": "vitest run",
    "check": "biome check ."
  },
  "dependencies": {
    "three": "^0.185.0",
    "react": "^19.0.0",
    "react-dom": "^19.0.0",
    "@react-three/fiber": "^9.0.0",
    "@react-three/drei": "^10.0.0",
    "@react-three/postprocessing": "^3.0.0",
    "postprocessing": "^6.36.0",
    "@react-three/rapier": "^2.1.0",
    "three-mesh-bvh": ">=0.9.11",
    "three-bvh-csg": ">=0.0.17",
    "camera-controls": "^2.9.0",
    "troika-three-text": ">=0.52.0",
    "zustand": "^5.0.0",
    "leva": "^0.10.0",
    "tweakpane": "^4.0.5",
    "lucide-react": "^0.475.0",
    "d3": "^7.9.0",
    "plotly.js-dist-min": "^3.0.0",
    "uplot": "^1.6.31",
    "mathjs": "^14.0.0",
    "gl-matrix": "^3.4.3",
    "simplex-noise": "^4.0.3",
    "h5wasm": ">=0.8.8",
    "apache-arrow": "^18.0.0",
    "comlink": "^4.4.2"
  },
  "devDependencies": {
    "@types/three": "^0.185.0",
    "@types/react": "^19.0.0",
    "@types/react-dom": "^19.0.0",
    "@types/d3": "^7.4.3",
    "@types/plotly.js-dist-min": "^2.3.4",
    "typescript": "^5.8.0",
    "vite": "^6.2.0",
    "@vitejs/plugin-react": "^4.3.4",
    "vite-plugin-glsl": "^1.3.1",
    "tailwindcss": "^4.0.0",
    "@tailwindcss/vite": "^4.0.0",
    "vitest": "^3.0.0",
    "@biomejs/biome": "^2.0.0"
  }
}
EOF

  # Approve trusted native build scripts for pnpm 11/12 (fixes ERR_PNPM_IGNORED_BUILDS on esbuild)
  cat << 'EOF' > "$TPL_DIR/pnpm-workspace.yaml"
allowBuilds:
  esbuild: true
  '@tailwindcss/oxide': true
EOF

  cat << 'EOF' > "$TPL_DIR/tsconfig.json"
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["ES2022", "DOM", "DOM.Iterable"],
    "module": "ESNext",
    "moduleResolution": "bundler",
    "jsx": "react-jsx",
    "strict": true,
    "noEmit": true,
    "skipLibCheck": true,
    "isolatedModules": true,
    "resolveJsonModule": true,
    "types": ["vite/client"]
  },
  "include": ["src"]
}
EOF

  cat << 'EOF' > "$TPL_DIR/vite.config.ts"
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import glsl from "vite-plugin-glsl";

export default defineConfig({
  plugins: [react(), tailwindcss(), glsl()],
  server: {
    host: "127.0.0.1",
    port: 5173,
    proxy: {
      "/api": "http://127.0.0.1:8000",
      "/ws": { target: "ws://127.0.0.1:8000", ws: true }
    }
  }
});
EOF

  cat << 'EOF' > "$TPL_DIR/biome.json"
{
  "formatter": { "enabled": true, "indentStyle": "space", "indentWidth": 2 },
  "linter": { "enabled": true, "rules": { "recommended": true } },
  "files": { "ignore": ["dist/**", "public/decoders/**"] }
}
EOF

  cat << 'EOF' > "$TPL_DIR/index.html"
<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>Off-Grid 2D/3D ML Lab Visualizer</title>
  </head>
  <body class="bg-slate-950 text-slate-100 m-0 overflow-hidden">
    <div id="root"></div>
    <script type="module" src="/src/main.tsx"></script>
  </body>
</html>
EOF

  cat << 'EOF' > "$TPL_DIR/src/index.css"
@import "tailwindcss";
html, body, #root { width: 100%; height: 100%; margin: 0; padding: 0; }
EOF

  cat << 'EOF' > "$TPL_DIR/src/main.tsx"
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "./index.css";
import { App } from "./App";

const rootEl = document.getElementById("root");
if (rootEl) {
  createRoot(rootEl).render(
    <StrictMode>
      <App />
    </StrictMode>
  );
}
EOF

  cat << 'EOF' > "$TPL_DIR/src/App.tsx"
import { useMemo, useRef } from "react";
import { Canvas, useFrame } from "@react-three/fiber";
import { GizmoHelper, GizmoViewport, Grid, OrbitControls } from "@react-three/drei";
import { useControls } from "leva";
import * as THREE from "three";

function LatentLattice({ count, speed }: { count: number; speed: number }) {
  const meshRef = useRef<THREE.InstancedMesh>(null);
  const dummy = useMemo(() => new THREE.Object3D(), []);

  useFrame(({ clock }) => {
    if (!meshRef.current) return;
    const t = clock.getElapsedTime() * speed;
    let idx = 0;
    const half = (count - 1) / 2;
    for (let x = 0; x < count; x++) {
      for (let z = 0; z < count; z++) {
        const px = (x - half) * 0.45;
        const pz = (z - half) * 0.45;
        const py = Math.sin(px * 1.2 + t) * Math.cos(pz * 1.2 + t) * 0.6;
        dummy.position.set(px, py, pz);
        dummy.scale.setScalar(0.14);
        dummy.updateMatrix();
        meshRef.current.setMatrixAt(idx++, dummy.matrix);
      }
    }
    meshRef.current.instanceMatrix.needsUpdate = true;
  });

  return (
    <instancedMesh ref={meshRef} args={[undefined, undefined, count * count]}>
      <sphereGeometry args={[1, 16, 16]} />
      <meshStandardMaterial color="#38bdf8" roughness={0.25} metalness={0.4} />
    </instancedMesh>
  );
}

export function App() {
  const { gridSize, speed } = useControls("Experiment", {
    gridSize: { value: 16, min: 4, max: 40, step: 2 },
    speed: { value: 1.0, min: 0.0, max: 4.0, step: 0.1 }
  });

  return (
    <div className="w-screen h-screen">
      <Canvas camera={{ position: [5, 4, 6], fov: 45 }} dpr={[1, 2]}>
        <color attach="background" args={["#020617"]} />
        <ambientLight intensity={0.45} />
        <directionalLight position={[6, 10, 6]} intensity={1.2} />
        <LatentLattice count={gridSize} speed={speed} />
        <Grid infiniteGrid fadeDistance={25} cellColor="#1e293b" sectionColor="#334155" />
        <OrbitControls makeDefault enableDamping />
        <GizmoHelper alignment="bottom-right" margin={[72, 72]}>
          <GizmoViewport />
        </GizmoHelper>
      </Canvas>
    </div>
  );
}
EOF

  # Populate local offline Draco & Basis/KTX2 WASM decoders from installed three package
  (
    cd "$TPL_DIR"
    pnpm install --store-dir "$PNPM_STORE_DIR"
    pnpm fetch --store-dir "$PNPM_STORE_DIR"
    if [[ -d node_modules/three/examples/jsm/libs/draco ]]; then
      cp -r node_modules/three/examples/jsm/libs/draco public/decoders/
    fi
    if [[ -d node_modules/three/examples/jsm/libs/basis ]]; then
      cp -r node_modules/three/examples/jsm/libs/basis public/decoders/
    fi
    pnpm run build || echo "    [WARN] Template build had warnings — inspect $TPL_DIR."
  )

  fi # end online JS/TS install fallback

  # Helper script to spawn a brand-new offline 2D/3D Three.js lab frontend using HDD pnpm store
  cat << EOF > "$SSD_ROOT/scripts/new-offline-threejs-lab.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_3d_experiment}"
mkdir -p "\$PROJ_DIR"
rsync -a --exclude node_modules --exclude dist "$TPL_DIR/" "\$PROJ_DIR/"
cd "\$PROJ_DIR"
pnpm install --offline --frozen-lockfile --store-dir "$PNPM_STORE_DIR"
echo ">>> Created offline Three.js + TypeScript + R3F lab at \$PROJ_DIR"
echo ">>> Local Draco/KTX2 decoders included at public/decoders/ (zero CDN calls)."
echo ">>> Start dev server: cd \$PROJ_DIR && pnpm dev"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-threejs-lab.sh"
fi

