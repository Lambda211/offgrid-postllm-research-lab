#!/usr/bin/env python3
"""
Static & Functional Auditor for the Modular Off-Grid Post-LLM Research Lab (v43).
"""
from __future__ import annotations

import ast
import http.client
import importlib.util
import json
import os
import re
import sqlite3
import subprocess
import sys
import tempfile
import threading
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

REPO_ROOT = Path(__file__).resolve().parent.parent
ORCHESTRATOR = REPO_ROOT / "scripts/setup_offgrid_postllm_lab.sh"
COMMON_SH = REPO_ROOT / "scripts/lib/common.sh"
STAGES_DIR = REPO_ROOT / "scripts/stages"
PYTHON_DIR = REPO_ROOT / "python"


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, str(path))
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def check_bash_syntax() -> list[Path]:
    sh_files = sorted(REPO_ROOT.rglob("*.sh"))
    assert len(sh_files) >= 32, f"Expected >= 32 shell scripts, found {len(sh_files)}"
    for sh in sh_files:
        r = subprocess.run(["bash", "-n", str(sh)], capture_output=True, text=True)
        assert r.returncode == 0, f"bash -n failed for {sh}:\n{r.stderr}"
    stages = sorted(STAGES_DIR.glob("*.sh"))
    assert len(stages) == 26, f"Expected 26 stage scripts, found {len(stages)}"
    print(f"[PASS] bash -n verified {len(sh_files)} shell scripts (incl. 26 modular stages + lib/common.sh)")
    return sh_files


def check_python_modules_and_no_embedded_blobs() -> None:
    py_files = sorted(p for p in REPO_ROOT.rglob("*.py") if "__pycache__" not in p.parts)
    repo_python_files = sorted(PYTHON_DIR.rglob("*.py"))
    assert len(repo_python_files) >= 24, f"Expected >= 24 standalone .py modules under python/, found {len(repo_python_files)}"
    for py in py_files:
        ast.parse(py.read_text(encoding="utf-8"), filename=str(py))
    print(f"[PASS] AST-parsed all {len(py_files)} Python files ({len(repo_python_files)} under python/)")

    pat_py_hd = re.compile(r'cat\s+<<\s*\'?[A-Z0-9_]+\'?\s*>\s*"[^"]+\.py"')
    for sh in sorted((REPO_ROOT / "scripts").rglob("*.sh")):
        txt = sh.read_text(encoding="utf-8")
        assert not pat_py_hd.search(txt), f"Embedded .py heredoc still found in {sh}"
        assert "MASTERY_12LABS_B64_EOF" not in txt, f"Base64 lab archive still embedded in {sh}"
    print("[PASS] Zero embedded .py heredocs and zero base64 lab blobs remain in scripts/")


def check_labs_and_handoff_context() -> None:
    lab_files = [p for p in (REPO_ROOT / "labs").rglob("*") if p.is_file() and "__pycache__" not in p.parts]
    assert len(lab_files) >= 96
    assert (REPO_ROOT / "AGENTS.md").exists()
    assert (REPO_ROOT / ".agent/rules/offgrid-lab-context.md").exists()
    assert (REPO_ROOT / ".gitattributes").exists()
    print(f"[PASS] Labs intact ({len(lab_files)} files) & Antigravity/VS Code handoff context verified")


def check_profiles_and_gpu_detection() -> None:
    r_help = subprocess.run(["bash", str(ORCHESTRATOR), "--help"], capture_output=True, text=True)
    assert r_help.returncode == 0 and "--profile <dual-drive|single-disk>" in r_help.stdout

    def probe_init(args: list[str]) -> str:
        cmd = f'source "{COMMON_SH}"; offgrid_parse_args {" ".join(args)}; offgrid_configure_storage_and_gpu; ' \
              'echo "PROFILE=$STORAGE_PROFILE DATA=$DATA_ROOT HDD=$HDD_MOUNT ALLOW=$ALLOW_SAME_FILESYSTEM ' \
              'VENDOR=$GPU_VENDOR GFX=$AMD_GFX_TARGET VIS=$GPU_VISIBLE_VAR IDX=$PYTORCH_WHEEL_INDEX FLAGS=$LLAMA_CMAKE_GPU_FLAGS"'
        r = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True)
        assert r.returncode == 0, f"Probe failed: {r.stderr}"
        return r.stdout

    out_def = probe_init(["--non-interactive"])
    assert "PROFILE=dual-drive" in out_def and "HDD=/mnt/lab-hdd" in out_def and "ALLOW=0" in out_def

    out_amd = probe_init(["--profile", "single-disk", "--single-root", "/tmp/lab_single", "--gpu", "amd", "--non-interactive"])
    assert "PROFILE=single-disk" in out_amd and "DATA=/tmp/lab_single/lab-data" in out_amd
    assert "VENDOR=amd" in out_amd and "GFX=gfx1201" in out_amd and "VIS=ROCR_VISIBLE_DEVICES" in out_amd
    assert "-DGPU_TARGETS=gfx1201" in out_amd and "ALLOW=1" in out_amd

    out_nv = probe_init(["--profile", "single-disk", "--gpu", "nvidia", "--non-interactive"])
    assert "VENDOR=nvidia" in out_nv and "cu128" in out_nv and "VIS=CUDA_VISIBLE_DEVICES" in out_nv and "-DGGML_CUDA=ON" in out_nv

    out_cpu = probe_init(["--profile", "single-disk", "--gpu", "cpu", "--non-interactive"])
    assert "VENDOR=cpu" in out_cpu and "/whl/cpu" in out_cpu
    print("[PASS] Storage profiles (dual-drive & single-disk) and GPU detection (AMD/NVIDIA/CPU) verified")


def check_parsers() -> None:
    ocw_mod = load_module(PYTHON_DIR / "harvesters/harvest_mit_ocw.py", "harvest_mit_ocw")
    assert ocw_mod.infer_dept("18-100a-real-analysis-fall-2020") == "18"
    with tempfile.TemporaryDirectory() as td:
        zp = Path(td) / "sample.zip"
        dest = Path(td) / "extracted"
        with zipfile.ZipFile(zp, "w") as zf:
            zf.writestr("notes/lec1.pdf", b"%PDF-1.4 sample")
            zf.writestr("videos/lec1.mp4", b"fakevideo")
            zf.writestr("../escape.txt", b"bad")
        f_cnt, _ = ocw_mod._safe_extract_no_video(zp, dest)
        assert f_cnt == 1 and not (dest / "videos/lec1.mp4").exists() and not (Path(td) / "escape.txt").exists()

    iclr_path = PYTHON_DIR / "harvesters/harvest_iclr_neurips.py"
    try:
        iclr_mod = load_module(iclr_path, "harvest_iclr_neurips")
        parsed = iclr_mod.parse_neurips_abstract_html(
            '<meta name="citation_title" content="Test"><h4>Abstract</h4><p>Hello world.</p>',
            1999,
            "abcdef1234567890",
        )
        assert parsed["title"] == "Test" and parsed["abstract"] == "Hello world."
    except ModuleNotFoundError:
        assert "def parse_neurips_abstract_html" in iclr_path.read_text(encoding="utf-8")
    print("[PASS] MIT OCW and historical NeurIPS/ICLR parsers verified")


def check_stage25_journals_harvester() -> None:
    import importlib.util
    import json
    import sqlite3

    j_script = PYTHON_DIR / "harvesters/harvest_journals_catalog.py"
    j_json = PYTHON_DIR / "harvesters/journals_list.json"
    assert j_script.exists(), f"Missing {j_script}"
    assert j_json.exists(), f"Missing {j_json}"

    # Verify Stage 25 calls the external Python script directly
    common_src = COMMON_SH.read_text(encoding="utf-8")
    stage25_src = (STAGES_DIR / "25_scientific_journals.sh").read_text(encoding="utf-8")
    assert 'STAGE_SCIENTIFIC_JOURNALS' in common_src and 'STAGE_SCIENTIFIC_JOURNALS' in stage25_src
    assert 'harvest_journals_catalog.py' in stage25_src
    assert 'journals_list.json' in stage25_src
    assert 'link_hdd "$JOURNALS_DIR"' in common_src

    # Validate JSON catalog (171 unique journals)
    catalog = json.loads(j_json.read_text(encoding="utf-8"))
    assert len(catalog) == 171, f"Expected 171 journals in journals_list.json, found {len(catalog)}"
    assert all(e.get("category") and e.get("name") for e in catalog)

    # AST + CLI --help on external harvest_journals_catalog.py
    ast.parse(j_script.read_text(encoding="utf-8"), filename=str(j_script))
    r_h = subprocess.run([sys.executable, str(j_script), "--help"], capture_output=True, text=True)
    assert r_h.returncode == 0 and "--arxiv-db" in r_h.stdout and "--download-pdfs" in r_h.stdout

    # Unit-test 3-layer arXiv deduplication & export in harvest_journals_catalog.py
    spec = importlib.util.spec_from_file_location("hjc_ci", str(j_script))
    hjc = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(hjc)

    with tempfile.TemporaryDirectory() as td:
        td_p = Path(td)
        ax_db = td_p / "manifest.sqlite"
        aconn = sqlite3.connect(str(ax_db))
        aconn.execute(
            "CREATE TABLE papers (arxiv_id TEXT PRIMARY KEY, primary_category TEXT, categories TEXT, year INT, yymm TEXT, latest_version TEXT, title TEXT, authors TEXT, abstract TEXT, pdf_path TEXT, pdf_downloaded INT, has_latex INT, latex_parquet TEXT, src_downloaded INT)"
        )
        aconn.executemany(
            "INSERT INTO papers VALUES (?, 'math.AG', 'math.AG', ?, '2401', 'v1', ?, 'A. Author', '', ?, 1, 1, '', 0)",
            [
                ("2401.12345", 2024, "Prismatic Cohomology and Condensed Stacks", "/tmp/2401.12345v1.pdf"),
                ("hep-th/9901001", 1999, "Non-Invertible Symmetries in 3D", "/tmp/hep-th_9901001v1.pdf"),
                ("2305.99999", 2023, "Exact Title Match Without Linked Arxiv Identifier In OpenAlex", "/tmp/2305.99999v1.pdf"),
            ],
        )
        aconn.commit()
        aconn.close()

        ax_idx = hjc.LocalArxivIndex(ax_db, require_downloaded=True)
        w_exact = {
            "id": "https://openalex.org/W1",
            "ids": {"arxiv": "https://arxiv.org/abs/2401.12345"},
            "doi": "https://doi.org/10.4007/annals.2025.201.1.1",
            "title": "Journal Version Title",
            "publication_year": 2025,
            "biblio": {"volume": "201", "issue": "1"},
            "authorships": [],
            "open_access": {"is_oa": True, "oa_status": "green", "oa_url": "https://arxiv.org/pdf/2401.12345.pdf"},
            "best_oa_location": {"pdf_url": "https://arxiv.org/pdf/2401.12345.pdf"},
            "locations": [],
        }
        r1 = hjc.parse_openalex_work(w_exact, "annals", "Annals", ax_idx)
        assert r1[11] == 1 and r1[13] == "exact_arxiv_id"

        w_title = {
            "id": "https://openalex.org/W2",
            "ids": {},
            "doi": "https://doi.org/10.1007/x",
            "title": "Exact Title Match Without Linked Arxiv Identifier In OpenAlex!",
            "publication_year": 2024,
            "biblio": {"volume": "15", "issue": "1"},
            "authorships": [],
            "open_access": {"is_oa": True, "oa_status": "gold", "oa_url": "https://journal.org/p.pdf"},
            "best_oa_location": {"pdf_url": "https://journal.org/p.pdf"},
            "locations": [],
        }
        r2 = hjc.parse_openalex_work(w_title, "annals", "Annals", ax_idx)
        assert r2[11] == 1 and r2[13] == "title_year_match"

        w_unique = {
            "id": "https://openalex.org/W3",
            "ids": {},
            "doi": "https://doi.org/10.1016/j.actamat.2025.01",
            "title": "Microstructure Evolution in High-Entropy Alloys Under Thermal Cycling",
            "publication_year": 2025,
            "biblio": {"volume": "284", "issue": "1"},
            "authorships": [],
            "open_access": {"is_oa": True, "oa_status": "gold", "oa_url": "https://example.org/alloy.pdf"},
            "best_oa_location": {"pdf_url": "https://example.org/alloy.pdf"},
            "locations": [],
        }
        r3 = hjc.parse_openalex_work(w_unique, "annals", "Annals", ax_idx)
        assert r3[11] == 0 and r3[14] == 1

        # Case 4: Paywalled at publisher, NOT in local Stage-20, BUT exists on remote arXiv -> rescued to arxiv_preprint!
        w_paywalled_remote_arxiv = {
            "id": "https://openalex.org/W4",
            "ids": {"arxiv": "https://arxiv.org/abs/2501.00042"},
            "doi": "https://doi.org/10.1007/s00222-025-0001",
            "title": "Paywalled Paper Rescued Via Global Arxiv Preprint",
            "publication_year": 2025,
            "biblio": {"volume": "240", "issue": "1"},
            "authorships": [{"author": {"display_name": "E. Preprinter"}}],
            "open_access": {"is_oa": False, "oa_status": "closed", "oa_url": None},
            "best_oa_location": None,
            "primary_location": {},
            "locations": [],
        }
        r4 = hjc.parse_openalex_work(w_paywalled_remote_arxiv, "annals", "Annals", ax_idx)
        assert r4[10] == "2501.00042" and r4[11] == 0 and r4[14] == 1 and r4[15] == "arxiv_preprint" and r4[17] == "https://arxiv.org/pdf/2501.00042.pdf"

        # Case 5: Truly Paywalled Only (no OA URL, no local arXiv, no remote arXiv) -> exported to paywalled_references.{md,csv,bib}!
        w_truly_paywalled = {
            "id": "https://openalex.org/W5",
            "ids": {},
            "doi": "https://doi.org/10.2307/1969999",
            "title": "Classic 1955 Paywalled Annals Paper With No Preprint",
            "publication_year": 1955,
            "biblio": {"volume": "62", "issue": "2", "first_page": "101", "last_page": "140"},
            "authorships": [{"author": {"display_name": "J. Classic"}}],
            "open_access": {"is_oa": False, "oa_status": "closed", "oa_url": None},
            "best_oa_location": None,
            "primary_location": {},
            "locations": [],
        }
        r5 = hjc.parse_openalex_work(w_truly_paywalled, "annals", "Annals", ax_idx)
        assert r5[11] == 0 and r5[14] == 0

        # Verify export generates paywalled_references.{md,csv,bib} and excludes local/rescued arXiv items from paywalled list
        out_d = td_p / "export_out"
        jconn = hjc.init_db(out_d / "journals_catalog.sqlite")
        jconn.execute("INSERT INTO sources VALUES ('annals','01_gen','Annals of Mathematics','Annals of Mathematics','S1','0003-486X','[]',0,5,'','done','openalex','',0)")
        jconn.executemany(
            "INSERT INTO articles (article_id,journal_slug,title,authors,pub_year,volume,issue,first_page,last_page,doi,arxiv_id,in_local_arxiv,local_arxiv_path,dedup_reason,is_oa,oa_status,oa_url,pdf_url,landing_page_url,license,reference_str) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            [r1, r2, r3, r4, r5],
        )
        jconn.commit()
        hjc.export_journal_reports(jconn, out_d)
        jconn.close()
        pw_md = (out_d / "01_gen/annals/paywalled_references.md").read_text()
        pw_bib = (out_d / "01_gen/annals/paywalled_references.bib").read_text()
        assert "Classic 1955 Paywalled Annals Paper With No Preprint" in pw_md
        assert "https://doi.org/10.2307/1969999" in pw_md
        assert "doi = {10.2307/1969999}" in pw_bib
        assert "Paywalled Paper Rescued Via Global Arxiv Preprint" not in pw_md

    assert 'JOURNALS_YEAR_MIN="${JOURNALS_YEAR_MIN:-}"' in common_src, "Stage 25 must default to all-time history"
    print("[PASS] Stage 25 all-time default, 171 journals, local+global arXiv rescue & paywalled MD/CSV/BibTeX export verified")




def check_backup_and_offline_fallback() -> None:
    common_src = COMMON_SH.read_text(encoding="utf-8")
    bscript = REPO_ROOT / "scripts/backup_ssd_to_hdd.sh"
    assert bscript.exists(), f"Missing {bscript}"
    r_bh = subprocess.run(["bash", str(bscript), "--help"], capture_output=True, text=True)
    assert r_bh.returncode == 0 and "--backup-dir" in r_bh.stdout and "--dry-run" in r_bh.stdout

    # Verify CLI flags & helper functions exist in provisioner
    r_ph = subprocess.run(["bash", str(ORCHESTRATOR), "--help"], capture_output=True, text=True)
    assert r_ph.returncode == 0 and "--prefer-backup" in r_ph.stdout and "--offline-only" in r_ph.stdout
    for sym in (
        "restore_from_backup()",
        "restore_tarball_from_backup()",
        "restore_conda_env_from_pack()",
        "restore_docker_image_offline()",
        "enable_local_apt_mirror_if_present()",
    ):
        assert sym in common_src, f"Missing backup fallback helper {sym}"

    # Live end-to-end backup -> wipe SSD -> offline-first restore round-trip test in temp dir!
    with tempfile.TemporaryDirectory() as td:
        td_p = Path(td)
        ssd_src = td_p / "ssd_orig"
        hdd_data = td_p / "hdd/lab-data"
        backup_dir = hdd_data / "ssd_backup"
        ssd_new = td_p / "ssd_rebuilt"

        # Seed mock SSD directories + a symlink to HDD (which backup MUST skip)
        (ssd_src / "models/gguf").mkdir(parents=True)
        (ssd_src / "models/gguf/test.gguf").write_text("MODEL_BYTES")
        (ssd_src / "lean/libraries/TauCeti").mkdir(parents=True)
        (ssd_src / "lean/libraries/TauCeti/Test.lean").write_text("theorem ok : True := trivial\n")
        (ssd_src / "library/qdrant_storage").mkdir(parents=True)
        (ssd_src / "library/qdrant_storage/raft.bin").write_text("QDRANT_STATE")
        (ssd_src / "toolchains/haskell").mkdir(parents=True)
        (ssd_src / "toolchains/haskell/marker").write_text("GHC_OK")
        (ssd_src / "envs/ml-core/bin").mkdir(parents=True)
        (ssd_src / "envs/ml-core/bin/python").write_text("#!/bin/sh\n")
        (hdd_data / "datasets").mkdir(parents=True)
        (hdd_data / "datasets/huge.bin").write_text("DO_NOT_COPY")
        os.symlink(hdd_data / "datasets", ssd_src / "datasets")

        # Run backup_ssd_to_hdd.sh (skipping conda-packs & apt/docker in sandbox)
        env_b = {
            **os.environ,
            "SSD_ROOT": str(ssd_src),
            "HDD_MOUNT": str(td_p / "hdd"),
            "DATA_ROOT": str(hdd_data),
            "SSD_BACKUP_DIR": str(backup_dir),
            "HOME": str(td_p / "fake_home"),
        }
        (td_p / "fake_home").mkdir()
        r_run = subprocess.run(
            ["bash", str(bscript), "--no-conda-packs", "--no-apt-docker"],
            env=env_b,
            capture_output=True,
            text=True,
        )
        assert r_run.returncode == 0, f"backup_ssd_to_hdd.sh failed:\n{r_run.stdout}\n{r_run.stderr}"
        assert (backup_dir / "backup_manifest.json").exists()
        assert (backup_dir / "models/gguf/test.gguf").read_text() == "MODEL_BYTES"
        assert (backup_dir / "srv_lab/lean/libraries/TauCeti/Test.lean").exists()
        assert (backup_dir / "srv_lab/library/qdrant_storage/raft.bin").exists()
        assert not (backup_dir / "srv_lab/datasets").exists()

        # Extract the backup helper functions from setup_offgrid_postllm_lab.sh & test restore into wiped ssd_new!
        h_start = common_src.index("# OFFLINE-FIRST / BACKUP-FIRST RESTORE HELPERS")
        h_end = common_src.index("# Helper to guarantee loopback Qdrant server", h_start)
        helpers_sh = common_src[h_start:h_end]

        test_restore = f"""#!/usr/bin/env bash
set -euo pipefail
PREFER_BACKUP=1
OFFLINE_ONLY=1
SSD_BACKUP_DIR="{backup_dir}"
CACHE_ROOT="{hdd_data / 'caches'}"
ANACONDA_DIR="{ssd_new / 'anaconda3'}"
DOCKER_IMAGES_DIR="{hdd_data / 'caches/docker_tarballs'}"
{helpers_sh}
restore_from_backup "models" "{ssd_new / 'models'}" "Models"
restore_from_backup "srv_lab/lean/libraries" "{ssd_new / 'lean/libraries'}" "Lean Vaults"
restore_from_backup "srv_lab/library/qdrant_storage" "{ssd_new / 'library/qdrant_storage'}" "Qdrant"
# Verify missing item cleanly returns non-zero (triggers internet fallback when OFFLINE_ONLY=0)
if restore_from_backup "srv_lab/nonexistent" "{ssd_new / 'none'}" "Missing"; then
  exit 99
fi
"""
        r_rest = subprocess.run(["bash", "-c", test_restore], capture_output=True, text=True)
        assert r_rest.returncode == 0, f"Restore test failed:\n{r_rest.stdout}\n{r_rest.stderr}"
        assert (ssd_new / "models/gguf/test.gguf").read_text() == "MODEL_BYTES"
        assert (ssd_new / "lean/libraries/TauCeti/Test.lean").exists()
        assert (ssd_new / "library/qdrant_storage/raft.bin").read_text() == "QDRANT_STATE"

    print("[PASS] SSD -> HDD backup_ssd_to_hdd.sh & offline-first restore fallback round-trip verified")



def check_llm_trace_proxy() -> None:
    proxy_mod = load_module(PYTHON_DIR / "mcp_servers/llm_trace_proxy.py", "llm_trace_proxy")

    msgs = [
        {"role": "user", "content": "hi"},
        {"role": "tool", "tool_call_id": "orphan-after-compaction", "name": "gpu_status", "content": "64GB"},
        {"role": "assistant", "content": "", "tool_calls": [
            {"id": "chatcmpl-tool-1111111111111111", "type": "function", "function": {"name": "a", "arguments": "{}"}},
            {"id": "chatcmpl-tool-1111111111111111", "type": "function", "function": {"name": "b", "arguments": "{}"}},
        ]},
        {"role": "tool", "tool_call_id": "chatcmpl-tool-1111111111111111", "content": "res_a"},
        {"role": "tool", "tool_call_id": "wrong-id-999", "content": "res_b"},
    ]
    san, fixes = proxy_mod.sanitize_messages_for_nemochonk(msgs)
    assert len(fixes) >= 3
    assert san[1]["role"] == "user" and "gpu_status" in san[1]["content"]
    id0, id1 = san[2]["tool_calls"][0]["id"], san[2]["tool_calls"][1]["id"]
    assert id0 != id1 and re.fullmatch(r"[A-Za-z0-9]{9}", id0) and re.fullmatch(r"[A-Za-z0-9]{9}", id1)
    assert san[3]["tool_call_id"] == id0 and san[4]["tool_call_id"] == id1

    received_bodies = []

    class MockUpstream(BaseHTTPRequestHandler):
        def log_message(self, *args):
            return

        def do_POST(self):
            n = int(self.headers.get("Content-Length", "0"))
            obj = json.loads(self.rfile.read(n).decode("utf-8"))
            received_bodies.append(obj)
            if obj.get("stream"):
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                chunk = {
                    "choices": [{
                        "delta": {
                            "tool_calls": [{
                                "index": 0,
                                "id": "call_long_stream_id_12345",
                                "type": "function",
                                "function": {"name": "gpu_status", "arguments": "{}"},
                            }]
                        }
                    }]
                }
                self.wfile.write(f"data: {json.dumps(chunk)}\n\ndata: [DONE]\n\n".encode("utf-8"))
                self.wfile.flush()
            else:
                out = json.dumps({
                    "choices": [{
                        "message": {
                            "role": "assistant",
                            "content": "ok",
                            "tool_calls": [{
                                "id": "call_long_json_id_99999",
                                "type": "function",
                                "function": {"name": "storage_status", "arguments": "{}"},
                            }],
                        }
                    }]
                }).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(out)))
                self.end_headers()
                self.wfile.write(out)

    with tempfile.TemporaryDirectory() as td:
        proxy_mod.ROLLOUT_DIR = Path(td) / "rollouts"
        proxy_mod.RETRY_BACKOFF_S = 0.05

        up_srv = ThreadingHTTPServer(("127.0.0.1", 0), MockUpstream)
        up_port = up_srv.server_address[1]
        threading.Thread(target=up_srv.serve_forever, daemon=True).start()

        class BoundProxy(proxy_mod.TraceProxyHandler):
            upstream_url = urlparse(f"http://127.0.0.1:{up_port}")
            tool_id_mode = "strict9"

        px_srv = ThreadingHTTPServer(("127.0.0.1", 0), BoundProxy)
        px_port = px_srv.server_address[1]
        threading.Thread(target=px_srv.serve_forever, daemon=True).start()

        try:
            # Non-streaming request -> response ID normalized to 9 chars
            c = http.client.HTTPConnection("127.0.0.1", px_port, timeout=10)
            c.request(
                "POST", "/v1/chat/completions",
                body=json.dumps({"model": "nemochonk-95b-profile-a", "stream": False, "messages": msgs}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            r = c.getresponse()
            assert r.status == 200
            r_json = json.loads(r.read().decode("utf-8"))
            out_tc_id = r_json["choices"][0]["message"]["tool_calls"][0]["id"]
            assert re.fullmatch(r"[A-Za-z0-9]{9}", out_tc_id)
            assert received_bodies[-1]["messages"][1]["role"] == "user"
            c.close()

            # Streaming SSE request -> SSE delta ID normalized to 9 chars
            c = http.client.HTTPConnection("127.0.0.1", px_port, timeout=10)
            c.request(
                "POST", "/v1/chat/completions",
                body=json.dumps({"model": "nemochonk-95b-profile-a", "stream": True, "messages": [{"role": "user", "content": "hi"}]}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            r = c.getresponse()
            sse_body = r.read().decode("utf-8")
            c.close()
            first_data = next(l[6:] for l in sse_body.splitlines() if l.startswith("data: {"))
            sse_id = json.loads(first_data)["choices"][0]["delta"]["tool_calls"][0]["id"]
            assert re.fullmatch(r"[A-Za-z0-9]{9}", sse_id)

            # Upstream down -> clean OpenAI JSON 502 error
            up_srv.shutdown()
            up_srv.server_close()
            c = http.client.HTTPConnection("127.0.0.1", px_port, timeout=10)
            c.request(
                "POST", "/v1/chat/completions",
                body=json.dumps({"model": "nemochonk-95b-profile-a", "messages": [{"role": "user", "content": "down"}]}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
            )
            r = c.getresponse()
            assert r.status == 502
            assert json.loads(r.read().decode("utf-8"))["error"]["code"] == 502
            c.close()

            # Verify JSONL rollouts recorded all 3 turns
            jsonl_files = list(proxy_mod.ROLLOUT_DIR.glob("agent_traces_*.jsonl"))
            assert len(jsonl_files) == 1
            recs = [json.loads(l) for l in jsonl_files[0].read_text(encoding="utf-8").splitlines() if l.strip()]
            assert len(recs) == 3
            assert recs[0]["tool_calls"] and recs[0]["tool_calls"][0]["name"] == "storage_status"
            assert recs[1]["tool_calls"] and recs[1]["tool_calls"][0]["name"] == "gpu_status"
            assert recs[2]["status"] == 502 and recs[2]["error"]
        finally:
            px_srv.shutdown()
            px_srv.server_close()

    print("[PASS] llm_trace_proxy.py strict9 request/SSE/JSON rewrite, upstream retry, 502 & JSONL rollout verified")


def check_regression_guards() -> None:
    for name in ("lab_tools_mcp.py", "local_docs_mcp.py", "research_library_mcp.py"):
        txt = (PYTHON_DIR / "mcp_servers" / name).read_text(encoding="utf-8")
        assert "from mcp.server.mcpserver import MCPServer as FastMCP" in txt

    s14 = (STAGES_DIR / "14_kilo_unified_config.sh").read_text(encoding="utf-8")
    assert '"npx", "--offline"' not in s14
    assert "mcp-server-memory" in s14 and "mcp-server-sequential-thinking" in s14
    assert 'git -C "$SSD_ROOT/workspace" init' in s14 and "chore: initialize workspace repository" in s14
    assert "NEMOCHONK_TOOL_ID_MODE" in s14 and "llm_trace_proxy.py" in s14
    assert s14.count('":memory:", "--read-write"') == 3, "duckdb-datasets :memory: requires --read-write in all 3 MCP configs"
    assert '$SSD_ROOT/envs/sqlite-mcp/bin/mcp-server-sqlite' in s14 and '$NPM_CONFIG_PREFIX/bin/mcp-server-sqlite' not in s14

    mcp_test_mod = load_module(PYTHON_DIR / "tools/test_all_mcps_verbose.py", "test_all_mcps_verbose")
    assert mcp_test_mod._pick_arg_name({"properties": {"sql": {"type": "string"}}, "required": ["sql"]}, ("sql", "query"), "query") == "sql"
    assert mcp_test_mod._pick_arg_name({"properties": {"query": {"type": "string"}}, "required": ["query"]}, ("sql", "query"), "sql") == "query"

    s12 = (STAGES_DIR / "12_lean_mcp_and_search.sh").read_text(encoding="utf-8")
    assert "lean-explore-mcp" in s12 and '"lean-explore[local]" "mcp>=1.10,<2.0"' in s12 and '"mcp>=2.0" lean-lsp-mcp' in s12
    assert "lean-mcp/bin/lean-explore" not in s12 and "--loogle-local --help" not in s12
    assert "lean-explore-mcp/bin/lean-explore" in s14 and "lean-mcp/bin/lean-explore" not in s14

    s08 = (STAGES_DIR / "08_agents_and_repos.sh").read_text(encoding="utf-8")
    assert "-DGPU_TARGETS=" in s08 and "-DLLAMA_CURL=OFF" not in s08
    assert "jupyter-mcp-server httpx" in s08, "jupyter-mcp venv must explicitly install httpx alongside jupyter-mcp-server"
    assert "@modelcontextprotocol/server-sqlite" not in s08 and "envs/sqlite-mcp" in s08 and "mcp-server-sqlite" in s08

    print("[PASS] All MCP SDK, Node binary, Lean split-venv, git-repo, ROCm CMake & strict9 regression guards passed")


def main() -> None:
    print(f"=== Auditing Modular Off-Grid Research Lab Repository: {REPO_ROOT} ===")
    check_bash_syntax()
    check_python_modules_and_no_embedded_blobs()
    check_labs_and_handoff_context()
    check_profiles_and_gpu_detection()
    check_parsers()
    check_stage25_journals_harvester()
    check_backup_and_offline_fallback()
    check_llm_trace_proxy()
    check_regression_guards()
    print("=== ALL MODULAR PROVISIONER, PYTHON & PROXY AUDITS PASSED ===")


if __name__ == "__main__":
    main()
