#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 6: FULL LOCAL HASKELL TOOLCHAIN (GHCUP/GHC/CABAL/STACK/HLS) ON SSD
# ==============================================================================
if [[ "$STAGE_HASKELL_FULL" -eq 1 ]]; then
  echo ">>> [Stage 6/25] Installing full Haskell toolchain (GHCup, GHC, Cabal, Stack, HLS) & libs (backup-first)..."
  HS_WS="$HASKELL_ROOT/num-workspace"
  HS_GL_TPL="$HASKELL_ROOT/gl-viz-template"
  _HS_RESTORED=0
  restore_from_backup "srv_lab/toolchains/haskell" "$HASKELL_ROOT" "Full Haskell Stack (GHCup/Cabal/HLS/Templates)" && _HS_RESTORED=1 || true

  if [[ "$_HS_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then
  if [[ ! -x "$HASKELL_ROOT/.ghcup/bin/ghcup" ]]; then
    curl --proto '=https' --tlsv1.2 -sSf https://get-ghcup.haskell.org | \
      GHCUP_INSTALL_BASE_PREFIX="$HASKELL_ROOT" \
      BOOTSTRAP_HASKELL_NONINTERACTIVE=1 \
      BOOTSTRAP_HASKELL_GHC_VERSION=recommended \
      BOOTSTRAP_HASKELL_CABAL_VERSION=recommended \
      BOOTSTRAP_HASKELL_INSTALL_STACK=1 \
      BOOTSTRAP_HASKELL_INSTALL_HLS=1 \
      BOOTSTRAP_HASKELL_ADJUST_BASHRC=0 \
      sh
  fi

  ghcup --version
  ghc --version
  cabal --version
  stack --version || true
  haskell-language-server-wrapper --version || true

  cabal update

  HS_WS="$HASKELL_ROOT/num-workspace"
  mkdir -p "$HS_WS/src"

  cat << 'EOF' > "$HS_WS/offgrid-hs-numerics.cabal"
cabal-version:      3.0
name:               offgrid-hs-numerics
version:            0.2.0.0
synopsis:           Pre-cached offline Haskell exhaustive numerical & algorithmic computing workspace
build-type:         Simple

library
    exposed-modules:  LabNumerics
    hs-source-dirs:   src
    default-language: GHC2021
    ghc-options:      -O2 -Wall
    build-depends:
        -- Core & Systems Primitives
        base,
        containers,
        unordered-containers,
        bytestring,
        text,
        primitive,
        deepseq,
        hashable,
        -- Parallelism, Concurrency & Effects
        parallel,
        async,
        stm,
        mtl,
        transformers,
        -- Algorithmic Data Structures, Sorting, Priority Queues, Graphs, Search & Memoization
        vector,
        vector-algorithms,
        hashtables,
        bitvec,
        psqueues,
        pqueue,
        heaps,
        fingertree,
        dlist,
        enummapset,
        ilist,
        split,
        equivalence,
        fgl,
        algebraic-graphs,
        search-algorithms,
        MemoTrie,
        -- Categorical Abstractions, Optics & Recursion Schemes (Structured DP / Type-Safe Algorithms)
        recursion-schemes,
        microlens-platform,
        bifunctors,
        profunctors,
        comonad,
        free,
        kan-extensions,
        adjunctions,
        semigroupoids,
        semirings,
        distributive,
        -- Multidimensional Arrays, Dense Linear Algebra & Automatic Differentiation
        massiv,
        hmatrix,
        hmatrix-gsl,
        hmatrix-special,
        linear,
        ad,
        -- Numerical Analysis, Special Functions, Precision, Interval/Log Arithmetic, Number Theory & Combinatorics
        scientific,
        log-domain,
        intervals,
        ieee754,
        erf,
        math-functions,
        integration,
        arithmoi,
        primes,
        exact-combinatorics,
        -- Probability, Statistics & Fast PRNGs
        statistics,
        mwc-random,
        random,
        -- Symbolic Verification & SMT Solvers (Z3 / CVC5 via SBV)
        sbv,
        -- Serialization, Property Testing & Time/Allocation Benchmarking
        aeson,
        cassava,
        QuickCheck,
        hedgehog,
        tasty,
        tasty-quickcheck,
        tasty-hedgehog,
        tasty-hunit,
        criterion,
        tasty-bench,
        weigh,
        -- GPU Graphics, OpenGL, Windowing, Color & Image I/O
        OpenGL,
        OpenGLRaw,
        gl,
        GLUT,
        GLFW-b,
        sdl2,
        JuicyPixels,
        colour,
        -- Terminal UI & Instant CLI Plotting (Live SSH/tmux Dashboards)
        brick,
        vty,
        granite,
        gnuplot,
        matplotlib,
        -- Local Web Frontends, Live Streaming & HTML/WebSockets (Haskell <-> Browser / Three.js)
        warp,
        wai,
        wai-websockets,
        websockets,
        scotty,
        lucid2,
        blaze-html
EOF

  cat << 'EOF' > "$HS_WS/cabal.project"
packages: .
optimization: 2
EOF

  cat << 'EOF' > "$HS_WS/src/LabNumerics.hs"
module LabNumerics (sanityCheck) where

import Algorithm.Search qualified as Search
import Control.Monad.ST (runST)
import Data.Vector.Algorithms.Intro qualified as VIntro
import Data.Vector.Unboxed qualified as VU
import Numeric.AD qualified as AD
import Data.Colour.SRGB (sRGB)
import Graphics.Rendering.OpenGL qualified as GL
import Numeric.LinearAlgebra qualified as LA
import Numeric.Log qualified as Log
import Statistics.Sample qualified as Stats

sanityCheck :: (Double, Double, Double, Maybe (Int, [Int]), [Int], Double)
sanityCheck =
  let m = (2 LA.>< 2) [4.0, 1.0, 1.0, 3.0 :: Double]
      detM = LA.det m
      df = AD.diff (\x -> x * x + sin x) (1.0 :: Double)
      mu = Stats.mean (VU.fromList [1.0, 2.0, 3.0, 4.0])
      shortest = Search.dijkstra (\n -> [n + 1, n * 2]) (\_ _ -> (1 :: Int)) (== 10) 1
      sorted = VU.toList $ runST $ do
        mv <- VU.thaw (VU.fromList [5, 1, 4, 2, 3 :: Int])
        VIntro.sort mv
        VU.unsafeFreeze mv
      logSum = Log.ln (Log.Exp 0.0 + Log.Exp 0.0)
      _sampleColor = sRGB (0.2 :: Double) 0.6 0.9
      _sampleVertex = GL.Vertex3 (0.0 :: GL.GLfloat) 0.0 0.0
  in (detM, df, mu, shortest, sorted, logSum)
EOF

  (
    cd "$HS_WS"
    cabal freeze
    cabal build --only-dependencies
    cabal build
  )

  # Extended Haskell Scientific, Optimization, Tensor/AD, Geometry, FFT & C-FFI Packages
  # Installed individually into $CABAL_DIR offline cache so any single lagging GHC bound never blocks the core build
  EXTENDED_HS_PKGS=(
    # Extended Numerical, Optimization, Tensor AD & C++ FFI
    hmatrix-glpk
    sparse-linear-algebra
    orthotope
    horde-ad
    backprop
    monad-bayes
    fft
    carray
    repa
    matrix
    exact-real
    linear-programming
    union-find
    data-memocombinators
    lrucache
    bloomfilter
    lens
    optics
    inline-c
    inline-c-cpp
    ghc-typelits-natnormalise
    ghc-typelits-knownnat
    mwc-probability
    massiv-io
    # GPU 3D/2D Real-Time Visualization & Immediate-Mode Scientific UI (Dear ImGui 3.0 + ImPlot + ImNodes + Vulkan)
    dear-imgui
    dear-imgui-raw
    dear-imgui-raw-implot
    dear-imgui-raw-imnodes
    dear-imgui-impl-opengl3
    dear-imgui-impl-glfw
    dear-imgui-impl-sdl2
    dear-imgui-impl-vulkan
    vulkan
    vulkan-utils
    VulkanMemoryAllocator
    gloss
    h-raylib
    sdl2-gfx
    sdl2-ttf
    sdl2-image
    # 2D Plotting, Vector Diagrams, Rasterization, Graphviz & Math Animation
    Chart
    Chart-diagrams
    Chart-cairo
    diagrams-lib
    diagrams-svg
    diagrams-cairo
    Rasterific
    svg-builder
    graphviz
    reanimate
    hvega
    # Native Desktop GUIs & Reactive/Type-Safe Web Frontends
    monomer
    gi-gtk
    hyperbole
    threepenny-gui
    servant-server
    clay
    miso
  )
  for extra_hs in "${EXTENDED_HS_PKGS[@]}"; do
    cabal install --lib --package-env="$HS_WS/.ghc.env.extras" "$extra_hs" 2>/dev/null || \
      cabal install --lib --allow-newer=base --package-env="$HS_WS/.ghc.env.extras" "$extra_hs" 2>/dev/null || \
      echo "    [INFO] Optional Haskell package skipped on current GHC: $extra_hs"
  done

  # Clone Cutting-Edge Haskell Numerical, AD, Array, Geometry & PPL Reference Repositories (SSD)
  cd "$HASKELL_ROOT/repos"
  HS_REPOS=(
    # Numerical, AD, Array, Geometry, PPL & Graphs
    "https://github.com/Mikolaj/horde-ad.git"
    "https://github.com/haskell-numerics/hmatrix.git"
    "https://github.com/lehins/massiv.git"
    "https://github.com/noinia/hgeometry.git"
    "https://github.com/tweag/monad-bayes.git"
    "https://github.com/AccelerateHS/accelerate.git"
    "https://github.com/snowleopard/alga.git"
    # GPU Graphics (Dear ImGui 3.0 + ImPlot + ImNodes, Vulkan), Native GUI, TUI, Animation & Web Frontend
    "https://github.com/haskell-game/dear-imgui.hs.git"
    "https://github.com/expipiplus1/vulkan.git"
    "https://github.com/fjvallarino/monomer.git"
    "https://github.com/jtdaugherty/brick.git"
    "https://github.com/seanhess/hyperbole.git"
    "https://github.com/reanimate/reanimate.git"
  )
  for url in "${HS_REPOS[@]}"; do
    name="$(basename "$url" .git)"
    [[ -d "$name" ]] || git clone --depth 1 --recurse-submodules --shallow-submodules "$url" "$name" || true
  done

  # Pre-build dear-imgui.hs (v3.0: Dear ImGui + ImPlot + ImNodes + OpenGL3/GLFW/SDL2/Vulkan backends)
  # directly from its local repo w/ C++ submodules so it is 100% compiled & cached in $CABAL_DIR offline!
  if [[ -d "$HASKELL_ROOT/repos/dear-imgui.hs" ]]; then
    echo "    Pre-building dear-imgui.hs (OpenGL3 + GLFW + SDL2 + ImPlot + ImNodes) into offline Cabal store..."
    (
      cd "$HASKELL_ROOT/repos/dear-imgui.hs"
      git submodule update --init --recursive --depth 1 || true
      cabal build all --allow-newer=base || echo "    [WARN] Partial build in dear-imgui.hs — check flags for current GHC."
    )
  fi

  # 6B. Build Pre-Cached, Frozen Offline OpenGL 3.3 Core + GLFW-b Experiment Visualizer Template
  #     Compiles a real interactive 3D GPU field/point-cloud visualizer (60 FPS orbit camera,
  #     GLSL shaders, pause/step/reset, PNG frame capture via JuicyPixels) and freezes its plan!
  HS_GL_TPL="$HASKELL_ROOT/gl-viz-template"
  mkdir -p "$HS_GL_TPL/app"

  cat << 'EOF' > "$HS_GL_TPL/offgrid-hs-gl-viz.cabal"
cabal-version:      3.0
name:               offgrid-hs-gl-viz
version:            0.1.0.0
synopsis:           Offline Haskell OpenGL 3.3 Core + GLFW-b Real-Time Experiment Visualizer
build-type:         Simple

executable hs-gl-viz
    main-is:          Main.hs
    hs-source-dirs:   app
    default-language: GHC2021
    ghc-options:      -O2 -threaded -rtsopts -with-rtsopts=-N -Wall
    build-depends:
        base,
        bytestring,
        vector,
        linear,
        OpenGL,
        GLFW-b,
        JuicyPixels,
        colour,
        massiv,
        hmatrix
EOF

  cat << 'EOF' > "$HS_GL_TPL/cabal.project"
packages: .
optimization: 2
EOF

  cat << 'EOF' > "$HS_GL_TPL/app/Main.hs"
{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Codec.Picture (DynamicImage (ImageRGB8), Image (..), PixelRGB8, savePngImage)
import Control.Monad (unless, when)
import Data.ByteString.Char8 qualified as BS
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.Vector.Storable qualified as VS
import Data.Word (Word8)
import Foreign.Marshal.Array (allocaArray)
import Foreign.Ptr (Ptr, nullPtr, plusPtr)
import Foreign.Storable (peekByteOff, sizeOf)
import Graphics.Rendering.OpenGL (($=))
import Graphics.Rendering.OpenGL qualified as GL
import Graphics.UI.GLFW qualified as GLFW
import Linear (M44, V3 (..), V4 (..), (!*!), lookAt, perspective)
import System.Exit (exitFailure)

data CamState = CamState
  { camYaw   :: !Float
  , camPitch :: !Float
  , camDist  :: !Float
  , simTime  :: !Float
  , paused   :: !Bool
  , frameIdx :: !Int
  }

vertShaderSrc :: BS.ByteString
vertShaderSrc = BS.unlines
  [ "#version 330 core"
  , "layout (location = 0) in vec3 aPos;"
  , "layout (location = 1) in vec3 aCol;"
  , "uniform mat4 uMVP;"
  , "out vec3 vCol;"
  , "void main() {"
  , "  gl_Position = uMVP * vec4(aPos, 1.0);"
  , "  gl_PointSize = 4.5;"
  , "  vCol = aCol;"
  , "}"
  ]

fragShaderSrc :: BS.ByteString
fragShaderSrc = BS.unlines
  [ "#version 330 core"
  , "in vec3 vCol;"
  , "out vec4 FragColor;"
  , "void main() {"
  , "  vec2 c = gl_PointCoord - vec2(0.5);"
  , "  if (dot(c, c) > 0.25) discard;"
  , "  FragColor = vec4(vCol, 1.0);"
  , "}"
  ]

compileShader :: GL.ShaderType -> BS.ByteString -> IO GL.Shader
compileShader stype shaderSrc = do
  sh <- GL.createShader stype
  GL.shaderSourceBS sh $= shaderSrc
  GL.compileShader sh
  ok <- GL.get (GL.compileStatus sh)
  unless ok $ do
    err <- GL.get (GL.shaderInfoLog sh)
    putStrLn ("Shader compile error: " <> err)
    exitFailure
  pure sh

buildProgram :: IO GL.Program
buildProgram = do
  vs <- compileShader GL.VertexShader vertShaderSrc
  fs <- compileShader GL.FragmentShader fragShaderSrc
  prog <- GL.createProgram
  GL.attachShader prog vs
  GL.attachShader prog fs
  GL.linkProgram prog
  ok <- GL.get (GL.linkStatus prog)
  unless ok $ do
    err <- GL.get (GL.programInfoLog prog)
    putStrLn ("Program link error: " <> err)
    exitFailure
  GL.deleteObjectName vs
  GL.deleteObjectName fs
  pure prog

-- | Generate interleaved [x, y, z, r, g, b] vertices for an evolving 3D experiment field.
--   Replace this function with your live simulation, optimization trajectory, or PDE state.
sampleField :: Int -> Float -> VS.Vector GL.GLfloat
sampleField n t = VS.generate (n * n * 6) $ \k ->
  let idx  = k `div` 6
      comp = k `mod` 6
      ix   = idx `mod` n
      iz   = idx `div` n
      half = fromIntegral (n - 1) / 2.0
      x    = (fromIntegral ix - half) * (6.0 / fromIntegral n)
      z    = (fromIntegral iz - half) * (6.0 / fromIntegral n)
      r2   = x * x + z * z
      y    = sin (sqrt r2 * 2.2 - t * 2.0) * exp (-0.12 * r2) * 1.4
      u    = max 0.0 (min 1.0 ((y + 1.0) * 0.5))
  in case comp of
       0 -> x
       1 -> y
       2 -> z
       3 -> 0.15 + 0.85 * u
       4 -> 0.45 + 0.40 * (1.0 - abs (2.0 * u - 1.0))
       _ -> 0.95 - 0.70 * u

m44ToRowMajorList :: M44 Float -> [GL.GLfloat]
m44ToRowMajorList (V4 (V4 a b c d) (V4 e f g h) (V4 i j k l) (V4 m n o p)) =
  [a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p]

exportFramePng :: Int -> Int -> FilePath -> IO ()
exportFramePng w h outPath = do
  let nBytes = w * h * 3
  pixels <- allocaArray nBytes $ \(ptr :: Ptr GL.GLubyte) -> do
    GL.rowAlignment GL.Pack $= 1
    GL.readPixels
      (GL.Position 0 0)
      (GL.Size (fromIntegral w) (fromIntegral h))
      (GL.PixelData GL.RGB GL.UnsignedByte ptr)
    VS.generateM nBytes $ \i -> do
      let px = i `div` 3
          ch = i `mod` 3
          x  = px `mod` w
          y  = (h - 1) - (px `div` w)
      peekByteOff ptr ((y * w + x) * 3 + ch) :: IO Word8
  savePngImage outPath (ImageRGB8 (Image w h pixels :: Image PixelRGB8))
  putStrLn ("Saved PNG frame -> " <> outPath)

main :: IO ()
main = do
  ok <- GLFW.init
  unless ok $ do
    putStrLn "Failed to initialize GLFW (ensure DISPLAY or WAYLAND_DISPLAY is active)."
    exitFailure

  GLFW.defaultWindowHints
  GLFW.windowHint (GLFW.WindowHint'ContextVersionMajor 3)
  GLFW.windowHint (GLFW.WindowHint'ContextVersionMinor 3)
  GLFW.windowHint (GLFW.WindowHint'OpenGLProfile GLFW.OpenGLProfile'Core)
  GLFW.windowHint (GLFW.WindowHint'OpenGLForwardCompat True)

  mWin <- GLFW.createWindow 1280 720 "Off-Grid Haskell OpenGL 3.3 Experiment Visualizer" Nothing Nothing
  win <- case mWin of
    Nothing -> GLFW.terminate >> putStrLn "Failed to create OpenGL 3.3 window." >> exitFailure
    Just w  -> pure w

  GLFW.makeContextCurrent (Just win)
  GLFW.swapInterval 1

  prog <- buildProgram
  mvpLoc <- GL.get (GL.uniformLocation prog "uMVP")

  vao <- GL.genObjectName
  vbo <- GL.genObjectName
  GL.bindVertexArrayObject $= Just vao
  GL.bindBuffer GL.ArrayBuffer $= Just vbo

  let stride = fromIntegral (6 * sizeOf (0 :: GL.GLfloat))
      off0   = nullPtr :: Ptr GL.GLfloat
      off3   = plusPtr nullPtr (3 * sizeOf (0 :: GL.GLfloat)) :: Ptr GL.GLfloat

  GL.vertexAttribPointer (GL.AttribLocation 0) $= (GL.ToFloat, GL.VertexArrayDescriptor 3 GL.Float stride off0)
  GL.vertexAttribArray (GL.AttribLocation 0) $= GL.Enabled
  GL.vertexAttribPointer (GL.AttribLocation 1) $= (GL.ToFloat, GL.VertexArrayDescriptor 3 GL.Float stride off3)
  GL.vertexAttribArray (GL.AttribLocation 1) $= GL.Enabled

  GL.depthFunc $= Just GL.Less
  GL.vertexProgramPointSize $= GL.Enabled
  GL.clearColor $= GL.Color4 0.02 0.04 0.09 1.0

  stateRef <- newIORef (CamState 0.65 0.55 8.0 0.0 False 0)

  GLFW.setKeyCallback win $ Just $ \_ key _ keyState _ -> do
    when (key == GLFW.Key'Space && keyState == GLFW.KeyState'Pressed) $
      modifyIORef' stateRef (\st -> st { paused = not (paused st) })
    when (key == GLFW.Key'R && keyState == GLFW.KeyState'Pressed) $
      modifyIORef' stateRef (\st -> st { camYaw = 0.65, camPitch = 0.55, camDist = 8.0, simTime = 0.0 })

  putStrLn "Controls: Arrows = Orbit | W/S = Zoom | Space = Pause/Resume | R = Reset | P = Save PNG | Esc = Quit"

  let gridN = 96
  loop win prog mvpLoc vao vbo stateRef gridN

  GLFW.destroyWindow win
  GLFW.terminate

loop
  :: GLFW.Window
  -> GL.Program
  -> GL.UniformLocation
  -> GL.VertexArrayObject
  -> GL.BufferObject
  -> IORef CamState
  -> Int
  -> IO ()
loop win prog mvpLoc vao vbo stateRef gridN = do
  shouldClose <- GLFW.windowShouldClose win
  esc <- GLFW.getKey win GLFW.Key'Escape
  unless (shouldClose || esc == GLFW.KeyState'Pressed) $ do
    GLFW.pollEvents
    kLeft  <- GLFW.getKey win GLFW.Key'Left
    kRight <- GLFW.getKey win GLFW.Key'Right
    kUp    <- GLFW.getKey win GLFW.Key'Up
    kDown  <- GLFW.getKey win GLFW.Key'Down
    kW     <- GLFW.getKey win GLFW.Key'W
    kS     <- GLFW.getKey win GLFW.Key'S
    kP     <- GLFW.getKey win GLFW.Key'P

    modifyIORef' stateRef $ \st ->
      let dyaw   = (if kRight == GLFW.KeyState'Pressed then 0.03 else 0)
                 - (if kLeft  == GLFW.KeyState'Pressed then 0.03 else 0)
          dpitch = (if kUp    == GLFW.KeyState'Pressed then 0.025 else 0)
                 - (if kDown  == GLFW.KeyState'Pressed then 0.025 else 0)
          ddist  = (if kS     == GLFW.KeyState'Pressed then 0.12 else 0)
                 - (if kW     == GLFW.KeyState'Pressed then 0.12 else 0)
      in st
           { camYaw   = camYaw st + dyaw
           , camPitch = max (-1.4) (min 1.4 (camPitch st + dpitch))
           , camDist  = max 2.0 (min 30.0 (camDist st + ddist))
           , simTime  = if paused st then simTime st else simTime st + 0.016
           , frameIdx = frameIdx st + 1
           }

    st <- readIORef stateRef
    (fbW, fbH) <- GLFW.getFramebufferSize win
    let w = max 1 fbW
        h = max 1 fbH
    GL.viewport $= (GL.Position 0 0, GL.Size (fromIntegral w) (fromIntegral h))
    GL.clear [GL.ColorBuffer, GL.DepthBuffer]

    let verts     = sampleField gridN (simTime st)
        numVerts  = VS.length verts `div` 6
        byteCount = fromIntegral (VS.length verts * sizeOf (0 :: GL.GLfloat))

    GL.bindVertexArrayObject $= Just vao
    GL.bindBuffer GL.ArrayBuffer $= Just vbo
    VS.unsafeWith verts $ \ptr ->
      GL.bufferData GL.ArrayBuffer $= (byteCount, ptr, GL.StreamDraw)

    let eye = V3
          (camDist st * cos (camPitch st) * sin (camYaw st))
          (camDist st * sin (camPitch st))
          (camDist st * cos (camPitch st) * cos (camYaw st))
        view = lookAt eye (V3 0 0 0) (V3 0 1 0)
        proj = perspective (pi / 4.0) (fromIntegral w / fromIntegral h) 0.1 100.0
        mvp  = proj !*! view

    GL.currentProgram $= Just prog
    glMat <- GL.newMatrix GL.RowMajor (m44ToRowMajorList mvp) :: IO (GL.GLmatrix GL.GLfloat)
    GL.uniform mvpLoc $= glMat
    GL.drawArrays GL.Points 0 (fromIntegral numVerts)

    when (kP == GLFW.KeyState'Pressed) $
      exportFramePng w h ("frame_" <> show (frameIdx st) <> ".png")

    GLFW.swapBuffers win
    loop win prog mvpLoc vao vbo stateRef gridN
EOF

  echo "    Freezing & compiling Haskell OpenGL 3.3 Core visualizer template ($HS_GL_TPL)..."
  (
    cd "$HS_GL_TPL"
    cabal freeze
    cabal build --only-dependencies
    cabal build
  )

  fi # end online Haskell install fallback

  # Helper script to spawn a new offline Haskell OpenGL 3.3 Core experiment visualizer
  cat << EOF > "$SSD_ROOT/scripts/new-offline-haskell-gl-app.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_hs_gl_experiment}"
mkdir -p "\$PROJ_DIR/app"
cp "$HS_GL_TPL/offgrid-hs-gl-viz.cabal" "\$PROJ_DIR/"
cp "$HS_GL_TPL/cabal.project" "\$PROJ_DIR/"
cp "$HS_GL_TPL/cabal.project.freeze" "\$PROJ_DIR/"
cp "$HS_GL_TPL/app/Main.hs" "\$PROJ_DIR/app/"
echo ">>> Created offline Haskell OpenGL 3.3 Core visualizer at \$PROJ_DIR"
echo ">>> Build & run offline:"
echo "    cd \$PROJ_DIR && CABAL_DIR=$CABAL_DIR cabal run --offline hs-gl-viz"
echo ">>> To add Dear ImGui 3.0 + ImPlot offline, append local package paths from $HASKELL_ROOT/repos/dear-imgui.hs to cabal.project."
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-haskell-gl-app.sh"

  # Verification script for Haskell OpenGL / Vulkan / Plotting offline build & GPU context
  cat << EOF > "$SSD_ROOT/scripts/verify-haskell-viz.sh"
#!/usr/bin/env bash
set -euo pipefail
echo "=== [1/3] Checking GPU OpenGL & Vulkan Drivers ==="
if command -v glxinfo >/dev/null 2>&1 && [[ -n "\${DISPLAY:-}" ]]; then
  glxinfo -B | grep -E "OpenGL vendor|OpenGL renderer|OpenGL core profile version" || true
else
  echo "    [INFO] No DISPLAY active (SSH/headless); skipping glxinfo."
fi
command -v vulkaninfo >/dev/null 2>&1 && vulkaninfo --summary 2>/dev/null | grep -E "deviceName|apiVersion" | head -n 6 || true

echo "=== [2/3] Offline Build Test: Spawning & Compiling Fresh Haskell OpenGL App (--offline) ==="
TMP_GL="\$(mktemp -d /tmp/hs-gl-verify-XXXXXX)"
trap 'rm -rf "\$TMP_GL"' EXIT
"$SSD_ROOT/scripts/new-offline-haskell-gl-app.sh" "\$TMP_GL" >/dev/null
(cd "\$TMP_GL" && CABAL_DIR="$CABAL_DIR" cabal build --offline hs-gl-viz)
echo "    [OK] Compiled fresh Haskell OpenGL 3.3 Core executable 100% offline!"

echo "=== [3/3] Checking Dear ImGui 3.0 + ImPlot + ImNodes Local Submodules ==="
if [[ -d "$HASKELL_ROOT/repos/dear-imgui.hs" ]]; then
  ls -1 "$HASKELL_ROOT/repos/dear-imgui.hs" | grep -E "dear-imgui|cabal.project" || true
fi
echo "=== Haskell Visualization Verification Complete ==="
EOF
  chmod +x "$SSD_ROOT/scripts/verify-haskell-viz.sh"

  cat << EOF > "$SSD_ROOT/scripts/new-offline-haskell-project.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_hs_project}"
mkdir -p "\$PROJ_DIR/src"
cp "$HS_WS/offgrid-hs-numerics.cabal" "\$PROJ_DIR/"
cp "$HS_WS/cabal.project" "\$PROJ_DIR/"
cp "$HS_WS/cabal.project.freeze" "\$PROJ_DIR/"
cp "$HS_WS/src/LabNumerics.hs" "\$PROJ_DIR/src/"
echo ">>> Created offline Haskell numerical project at \$PROJ_DIR"
echo ">>> Build offline with: CABAL_DIR=$CABAL_DIR cabal build --offline"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-haskell-project.sh"
fi

