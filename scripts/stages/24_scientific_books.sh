#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 24: OPEN-ACCESS SCIENTIFIC BOOKS + PERSONAL BOOK DROP-IN VAULT & QDRANT RAG
#   Stored strictly on 12 TB HDD ($BOOKS_DIR -> /mnt/lab-hdd/lab-data/books; symlinked at /srv/lab/books):
#     - $BOOKS_OPEN_ACCESS_DIR : Curated legally open-access ML/DL/RL, Mathematics, Physics,
#                                Logic & Lean 4 textbooks + optional OAPEN/DOAB STEM OA harvest
#     - $BOOKS_PERSONAL_DIR    : Dedicated drop-in folder for YOUR OWN books (PDF, EPUB, MD, TXT, TEX)
#                                Drop any books here (or set PERSONAL_BOOKS_SRC=/path/to/books) and
#                                re-run Stage 24 (or /srv/lab/scripts/index-personal-books.sh offline!)
#   Indexed incrementally into Qdrant collection `scientific_books_library` (INT8 in RAM, BF16 GPU,
#   checkpointed per file in SQLite WAL) and exposed via `local-research-library` MCP (`search_books`,
#   `list_books`, `read_book_pages`).
# ==============================================================================
if [[ "$STAGE_SCIENTIFIC_BOOKS" -eq 1 ]]; then
  echo ">>> [Stage 24/24] Setting up Open-Access Scientific Books + Personal Book Vault -> 12 TB HDD ($BOOKS_DIR)..."
  load_conda
  mkdir -p \
    "$BOOKS_OPEN_ACCESS_DIR"/{01_ml_dl_rl,02_math_algebra_topology_analysis,03_physics_qft_quantum,04_logic_hott_lean4,05_oapen_doab_stem,06_mit_ocw} \
    "$BOOKS_PERSONAL_DIR"

  # Helper: idempotent resumable PDF downloader (skips valid files > 32 KB)
  fetch_oa_book() {
    local dest="$1"
    local url="$2"
    local fallback_url="${3:-}"
    if [[ -f "$dest" ]] && [[ "$(stat -c%s "$dest" 2>/dev/null || echo 0)" -gt 32768 ]]; then
      return 0
    fi
    mkdir -p "$(dirname "$dest")"
    echo "      Fetching OA book: $(basename "$dest")"
    if aria2c -c -x 4 -s 4 --max-tries=3 --retry-wait=3 --connect-timeout=20 -d "$(dirname "$dest")" -o "$(basename "$dest")" "$url" 2>/dev/null; then
      if [[ "$(stat -c%s "$dest" 2>/dev/null || echo 0)" -gt 32768 ]]; then
        return 0
      fi
    fi
    rm -f "$dest" "${dest}.aria2"
    if [[ -n "$fallback_url" ]]; then
      echo "      Trying fallback URL for $(basename "$dest")..."
      aria2c -c -x 4 -s 4 --max-tries=3 --retry-wait=3 --connect-timeout=20 -d "$(dirname "$dest")" -o "$(basename "$dest")" "$fallback_url" 2>/dev/null || rm -f "$dest" "${dest}.aria2"
    fi
  }

  # --- 24A. Curated Legally Open-Access Scientific Textbooks & Monographs (~1-2 GB) ---
  if [[ "$STAGE_24A_OPEN_ACCESS_BOOKS" -eq 1 ]]; then
    echo "    [Stage 24A] Downloading curated open-access ML, Math, Physics, Logic & Lean 4 books..."

    # 1. Machine Learning, Deep Learning, RL, Probability & Convex Optimization
    ML_BOOKS="$BOOKS_OPEN_ACCESS_DIR/01_ml_dl_rl"
    UDL_PDF_URL="$(curl -fsSL --connect-timeout 15 "https://udlbook.github.io/udlbook/" 2>/dev/null \
      | grep -oE 'https://github\.com/udlbook/udlbook/releases/download/[^"]+\.pdf' | head -n 1 || true)"
    fetch_oa_book "$ML_BOOKS/Prince_Understanding_Deep_Learning.pdf" \
      "${UDL_PDF_URL:-https://github.com/udlbook/udlbook/releases/latest/download/udlbook.pdf}"

    PML1_URL="$(curl -fsSL --connect-timeout 15 "https://api.github.com/repos/probml/pml-book/releases/latest" 2>/dev/null \
      | grep -oE 'https://github\.com/probml/pml-book/releases/download/[^"]+book1\.pdf' | head -n 1 || true)"
    [[ -n "$PML1_URL" ]] && fetch_oa_book "$ML_BOOKS/Murphy_Probabilistic_ML_Book1_Intro.pdf" "$PML1_URL"
    PML2_URL="$(curl -fsSL --connect-timeout 15 "https://api.github.com/repos/probml/pml2-book/releases/latest" 2>/dev/null \
      | grep -oE 'https://github\.com/probml/pml2-book/releases/download/[^"]+book2\.pdf' | head -n 1 || true)"
    [[ -n "$PML2_URL" ]] && fetch_oa_book "$ML_BOOKS/Murphy_Probabilistic_ML_Book2_Advanced.pdf" "$PML2_URL"

    fetch_oa_book "$ML_BOOKS/Deisenroth_Faisal_Ong_Mathematics_for_Machine_Learning.pdf" \
      "https://mml-book.github.io/book/mml-book.pdf"
    fetch_oa_book "$ML_BOOKS/Boyd_Vandenberghe_Convex_Optimization.pdf" \
      "https://web.stanford.edu/~boyd/cvxbook/bv_cvxbook.pdf"
    fetch_oa_book "$ML_BOOKS/Boyd_Vandenberghe_Convex_Optimization_Slides.pdf" \
      "https://web.stanford.edu/~boyd/cvxbook/bv_cvxslides.pdf"
    fetch_oa_book "$ML_BOOKS/MacKay_Information_Theory_Inference_Learning_Algorithms.pdf" \
      "https://www.inference.org.uk/itprnn/book.pdf"
    fetch_oa_book "$ML_BOOKS/Sutton_Barto_Reinforcement_Learning_2nd_Ed.pdf" \
      "http://incompleteideas.net/book/RLbook2020.pdf" \
      "http://incompleteideas.net/book/bookdraft2017nov5.pdf"
    fetch_oa_book "$ML_BOOKS/Vershynin_High_Dimensional_Probability_2nd_Ed.pdf" \
      "https://www.math.uci.edu/~rvershyn/papers/HDP-book/HDP-2.pdf"
    fetch_oa_book "$ML_BOOKS/Hastie_Tibshirani_Friedman_Elements_of_Statistical_Learning.pdf" \
      "https://hastie.su.domains/ElemStatLearn/printings/ESLII_print12_toc.pdf" \
      "https://esl.hohoweiya.xyz/book/The%20Elements%20of%20Statistical%20Learning.pdf"

    # 2. Pure & Applied Mathematics (Linear Algebra, Measure/Analysis, AG, Topology, Category Theory)
    MATH_BOOKS="$BOOKS_OPEN_ACCESS_DIR/02_math_algebra_topology_analysis"
    fetch_oa_book "$MATH_BOOKS/Axler_Linear_Algebra_Done_Right_4th_Ed_OA.pdf" \
      "https://linear.axler.net/LADR4e.pdf"
    fetch_oa_book "$MATH_BOOKS/Axler_Measure_Integration_Real_Analysis_OA.pdf" \
      "https://measure.axler.net/MIRA.pdf"
    fetch_oa_book "$MATH_BOOKS/Vakil_The_Rising_Sea_Foundations_of_Algebraic_Geometry.pdf" \
      "https://math.stanford.edu/~vakil/216blog/FOAGoct2125public.pdf" \
      "https://math.stanford.edu/~vakil/216blog/FOAGnov1817public.pdf"
    fetch_oa_book "$MATH_BOOKS/Hatcher_Algebraic_Topology.pdf" \
      "https://pi.math.cornell.edu/~hatcher/AT/AT.pdf"
    fetch_oa_book "$MATH_BOOKS/Hatcher_Vector_Bundles_and_K_Theory.pdf" \
      "https://pi.math.cornell.edu/~hatcher/VBKT/VB.pdf"
    fetch_oa_book "$MATH_BOOKS/Riehl_Category_Theory_in_Context.pdf" \
      "https://emilyriehl.github.io/files/context.pdf" \
      "https://math.jhu.edu/~eriehl/161/context.pdf"

    # 3. Theoretical Physics, QFT, GR, Gauge Theory, StatMech & Quantum Computation
    PHYS_BOOKS="$BOOKS_OPEN_ACCESS_DIR/03_physics_qft_quantum"
    fetch_oa_book "$PHYS_BOOKS/Tong_Quantum_Field_Theory.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/qft/qft.pdf" \
      "https://www.ippp.dur.ac.uk/~mspannow/files/Tong_QFT.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_Gauge_Theory.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/gaugetheory/gt.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_General_Relativity.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/gr/gr.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_Statistical_Physics.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/statphys/sp.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_String_Theory.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/string/string.pdf"
    fetch_oa_book "$PHYS_BOOKS/Tong_Quantum_Hall_Effect.pdf" \
      "https://www.damtp.cam.ac.uk/user/tong/qhe/qhe.pdf"
    fetch_oa_book "$PHYS_BOOKS/Preskill_Topological_Quantum_Computation.pdf" \
      "https://www.preskill.caltech.edu/ph219/topological.pdf"
    fetch_oa_book "$PHYS_BOOKS/Preskill_Quantum_Computation_Ch1_to_6.pdf" \
      "https://www.lorentz.leidenuniv.nl/quantumcomputers/literature/preskill_1_to_6.pdf"

    # 4. Logic, Univalent Foundations (HoTT) & Lean 4 Open Books
    LOGIC_BOOKS="$BOOKS_OPEN_ACCESS_DIR/04_logic_hott_lean4"
    fetch_oa_book "$LOGIC_BOOKS/Open_Logic_Text_Complete.pdf" \
      "https://builds.openlogicproject.org/open-logic-complete.pdf"
    fetch_oa_book "$LOGIC_BOOKS/Open_Logic_Sets_Logic_Computation.pdf" \
      "https://builds.openlogicproject.org/courses/sets-logic-computation/slc-screen.pdf"
    fetch_oa_book "$LOGIC_BOOKS/HoTT_Book_Univalent_Foundations.pdf" \
      "https://hott.github.io/book/hott-online-1277-g3274cb3.pdf" \
      "https://homotopytypetheory.org/book/hott-online.pdf"

    cd "$LOGIC_BOOKS"
    LEAN_BOOK_REPOS=(
      "https://github.com/leanprover/theorem_proving_in_lean4.git"
      "https://github.com/leanprover-community/mathematics_in_lean.git"
      "https://github.com/leanprover-community/lean4-metaprogramming-book.git"
      "https://github.com/hrmacbeth/math2001.git"
    )
    for url in "${LEAN_BOOK_REPOS[@]}"; do
      name="$(basename "$url" .git)"
      [[ -d "$name" ]] || git clone --depth 1 "$url" "$name" || true
    done
  else
    echo "    [Stage 24A] Skipped (STAGE_24A_OPEN_ACCESS_BOOKS=0)"
  fi

  # --- 24B. Optional Peer-Reviewed Open-Access Monograph Harvester (OAPEN / DOAB API) ---
  install_python_asset "harvesters/fetch_oapen_stem_books.py" "$LIB_ROOT/fetch_oapen_stem_books.py"

  if [[ "$STAGE_24B_OAPEN_BULK" -eq 1 ]]; then
    echo "    [Stage 24B] Harvesting up to $OAPEN_MAX_BOOKS peer-reviewed STEM OA monographs via OAPEN/DOAB API..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/fetch_oapen_stem_books.py" \
      --max-books "$OAPEN_MAX_BOOKS" | tee -a "$LIB_ROOT/logs/fetch_oapen_books.log" || true
  else
    echo "    [Stage 24B] Optional OAPEN/DOAB bulk harvest skipped (set STAGE_24B_OAPEN_BULK=1 to enable)."
  fi

  # --- 24D. Full MIT OpenCourseWare Archive (Option 2: ALL ~2,588 Courses, Zero Video, ~65-85 GB HDD) ---
  install_python_asset "harvesters/harvest_mit_ocw.py" "$LIB_ROOT/harvest_mit_ocw.py"

  if [[ "$STAGE_24D_MIT_OCW" -eq 1 ]]; then
    echo "    [Stage 24D] Harvesting MIT OpenCourseWare courses (Option 2: ALL courses, NO video; polite & resumable)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_mit_ocw.py" \
      | tee -a "$LIB_ROOT/logs/harvest_mit_ocw.log" || true
  else
    echo "    [Stage 24D] Skipped (STAGE_24D_MIT_OCW=0)"
  fi

  # --- 24C. Drop-In README + Incremental Multi-Format Book Indexer (`index_books.py`) ---
  cat << 'EOF' > "$BOOKS_PERSONAL_DIR/README_PUT_YOUR_BOOKS_HERE.txt"
Drop your own scientific books and lecture notes anywhere inside this folder (subfolders allowed!).
Supported formats: .pdf, .epub, .xps, .fb2, .md, .txt, .tex

To index newly added or updated books into your local Qdrant RAG (100% offline-safe):
  /srv/lab/scripts/index-personal-books.sh

Or re-run Stage 24 of setup_offgrid_postllm_lab-v38.sh (or pass PERSONAL_BOOKS_SRC=/path/to/your_books).
Once indexed, Kilo Code & NemoChonk 95B can search and read them via:
  - search_books(query, source_tier="personal")
  - list_books(source_tier="personal")
  - read_book_pages(book_path, start_page, end_page)
EOF

  install_python_asset "indexers/index_books.py" "$LIB_ROOT/index_books.py"

  # Standalone 100%-offline helper script to sync & index new personal books anytime after air-gapping!
  cat << EOF > "$SSD_ROOT/scripts/index-personal-books.sh"
#!/usr/bin/env bash
set -euo pipefail
# Sync an optional source directory (passed as \$1) into $BOOKS_PERSONAL_DIR and incrementally index
# all newly dropped PDF / EPUB / MD / TXT / TEX books into loopback Qdrant (scientific_books_library).
if [[ -n "\${1:-}" && -d "\$1" ]]; then
  echo ">>> Copying personal books from \$1 -> $BOOKS_PERSONAL_DIR ..."
  rsync -ah --info=progress2 "\$1/" "$BOOKS_PERSONAL_DIR/"
fi
echo ">>> Ensuring loopback Qdrant server ($QDRANT_URL) is running..."
curl -fsS "$QDRANT_URL/collections" >/dev/null 2>&1 || "$SSD_ROOT/scripts/start-local-services.sh"
echo ">>> Incrementally indexing open-access & personal books into Qdrant..."
BOOKS_DIR="$BOOKS_DIR" LIB_ROOT="$LIB_ROOT" MODELS_DIR="$MODELS_DIR" \\
ARXIV_DOMAINS_DIR="$ARXIV_DOMAINS_DIR" QDRANT_URL="$QDRANT_URL" \\
PYTHONUNBUFFERED=1 "$ANACONDA_DIR/envs/lab-library-mcp/bin/python" -u "$LIB_ROOT/index_books.py" "\${@:2}"
EOF
  chmod +x "$SSD_ROOT/scripts/index-personal-books.sh"

  if [[ "$STAGE_24C_SYNC_AND_INDEX_BOOKS" -eq 1 ]]; then
    if [[ -n "$PERSONAL_BOOKS_SRC" && -d "$PERSONAL_BOOKS_SRC" ]]; then
      echo "    [Stage 24C] Syncing personal books from $PERSONAL_BOOKS_SRC -> $BOOKS_PERSONAL_DIR ..."
      rsync -ah --info=progress2 "$PERSONAL_BOOKS_SRC/" "$BOOKS_PERSONAL_DIR/"
    fi
    ensure_qdrant_running
    GPU_CNT="$(conda run -n lab-library-mcp python -c 'import torch; print(torch.cuda.device_count())' 2>/dev/null || echo 1)"
    if [[ "$GPU_CNT" -ge 2 ]]; then
      echo "    [Stage 24C] Incrementally indexing all open-access + MIT OCW + personal books across BOTH R9700 GPUs (BF16, checkpointed)..."
      PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=0" conda run --no-capture-output -n lab-library-mcp         python -u "$LIB_ROOT/index_books.py" --shard 0/2         2>&1 | tee -a "$LIB_ROOT/logs/index_books_gpu0.log" &
      BK_PID0=$!
      PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=1" conda run --no-capture-output -n lab-library-mcp         python -u "$LIB_ROOT/index_books.py" --shard 1/2         2>&1 | tee -a "$LIB_ROOT/logs/index_books_gpu1.log" &
      BK_PID1=$!
      wait "$BK_PID0" || true
      wait "$BK_PID1" || true
    else
      echo "    [Stage 24C] Incrementally indexing all open-access + MIT OCW + personal books into Qdrant (scientific_books_library)..."
      PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_books.py"         | tee -a "$LIB_ROOT/logs/index_books.log" || true
    fi
  else
    echo "    [Stage 24C] Skipped (STAGE_24C_SYNC_AND_INDEX_BOOKS=0)"
  fi
fi

