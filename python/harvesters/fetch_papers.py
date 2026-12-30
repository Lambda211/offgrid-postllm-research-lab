import json
import os
import tarfile
import time
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

LIB_ROOT = Path(os.environ.get("LIB_ROOT", "/srv/lab/library"))
PDF_DIR = Path(os.environ.get("LIB_PDF_DIR", str(LIB_ROOT / "pdfs")))
SRC_DIR = Path(os.environ.get("LIB_LATEX_DIR", str(LIB_ROOT / "latex_src")))

PAPERS = [
    # Foundations & Efficiency
    ("2106.09685", "lora"),
    ("2201.11903", "chain_of_thought"),
    ("2203.02155", "instructgpt"),
    ("2203.15556", "chinchilla_scaling_laws"),
    ("2205.14135", "flashattention_1"),
    ("2302.13971", "llama_1"),
    ("2305.10601", "tree_of_thoughts"),
    ("2305.14314", "qlora"),
    ("2305.18290", "dpo"),
    ("2305.20050", "lets_verify_step_by_step"),
    ("2307.08691", "flashattention_2"),
    ("2401.04088", "mixtral_of_experts"),
    ("2407.08608", "flashattention_3"),
    # Scale, MoE & Sparse Attention
    ("2405.04434", "deepseek_v2_mla"),
    ("2412.19437", "deepseek_v3"),
    ("2502.11089", "deepseek_native_sparse_attention"),
    ("2505.09388", "qwen3_technical_report"),
    ("2609.38832", "namoh_mixture_of_head_sparse_attention"),
    # Large Reasoning Models (LRMs), Test-Time Compute & RLVR
    ("2402.03300", "deepseekmath_grpo"),
    ("2403.09629", "quiet_star"),
    ("2408.03314", "scaling_test_time_compute_optimally"),
    ("2501.12599", "kimi_k1_5"),
    ("2501.12948", "deepseek_r1"),
    ("2501.17161", "sft_memorizes_rl_generalizes"),
    ("2501.19393", "s1_simple_test_time_scaling"),
    ("2502.03387", "limo_less_is_more_for_reasoning"),
    ("2502.14768", "logic_rl_rule_based_reasoning"),
    ("2503.14476", "dapo_open_source_rl"),
    ("2504.13837", "does_rl_incentivize_reasoning_beyond_base"),
    # Post-LLM, SSM, Latent Reasoning, Memory & Diffusion LMs
    ("2301.08243", "i_jepa"),
    ("2312.00752", "mamba_1"),
    ("2405.21060", "mamba_2_ssd"),
    ("2412.06769", "coconut_continuous_latent_thought"),
    ("2412.09871", "byte_latent_transformer"),
    ("2501.00663", "titans_test_time_memory"),
    ("2502.09992", "llada_diffusion_llm"),
    ("2504.12216", "d1_diffusion_llm_rl_reasoning"),
    ("2505.23648", "cot2_continuous_parallel_thought"),
    ("2511.15927", "diffumamba_diffusion_mamba"),
]

HEADERS = {"User-Agent": "OffGridResearchLab/1.0 (local-academic-archive)"}


def download_file(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 1024:
        return
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=60) as r, open(dest, "wb") as f:
        f.write(r.read())
    time.sleep(3.1)


catalog = []
bib_entries = []

for arxiv_id, slug in PAPERS:
    print(f"==> Fetching {arxiv_id} ({slug})...")
    pdf_path = PDF_DIR / f"{arxiv_id}_{slug}.pdf"
    src_tar = SRC_DIR / f"{arxiv_id}_{slug}.tar.gz"
    src_extract = SRC_DIR / f"{arxiv_id}_{slug}"

    try:
        api_url = f"http://export.arxiv.org/api/query?id_list={arxiv_id}"
        req = urllib.request.Request(api_url, headers=HEADERS)
        xml_data = urllib.request.urlopen(req, timeout=30).read()
        root = ET.fromstring(xml_data)
        ns = {"a": "http://www.w3.org/2005/Atom"}
        entry = root.find("a:entry", ns)
        title = " ".join(entry.find("a:title", ns).text.split())
        summary = " ".join(entry.find("a:summary", ns).text.split())
        published = entry.find("a:published", ns).text[:10]
        authors = [a.find("a:name", ns).text for a in entry.findall("a:author", ns)]

        download_file(f"https://export.arxiv.org/pdf/{arxiv_id}.pdf", pdf_path)
        download_file(f"https://export.arxiv.org/e-print/{arxiv_id}", src_tar)

        if not src_extract.exists():
            src_extract.mkdir(parents=True, exist_ok=True)
            try:
                with tarfile.open(src_tar, "r:*") as tf:
                    tf.extractall(src_extract, filter="data")
            except Exception:
                pass

        catalog.append(
            {
                "arxiv_id": arxiv_id,
                "slug": slug,
                "title": title,
                "published": published,
                "authors": authors,
                "abstract": summary,
                "pdf_path": str(pdf_path),
                "latex_dir": str(src_extract),
            }
        )

        author_str = " and ".join(authors[:6]) + (" and others" if len(authors) > 6 else "")
        bib_entries.append(
            f"@article{{{slug}_{published[:4]},\n"
            f"  title={{{title}}},\n"
            f"  author={{{author_str}}},\n"
            f"  year={{{published[:4]}}},\n"
            f"  eprint={{{arxiv_id}}},\n"
            f"  archivePrefix={{arXiv}},\n"
            f"  file={{:{pdf_path}:PDF}}\n}}\n"
        )
    except Exception as e:
        print(f"    [WARN] Failed {arxiv_id}: {e}")

(LIB_ROOT / "catalog.json").write_text(json.dumps(catalog, indent=2))
(LIB_ROOT / "library.bib").write_text("\n".join(bib_entries))
print(f">>> Saved {len(catalog)} papers to {LIB_ROOT}/catalog.json and library.bib")
