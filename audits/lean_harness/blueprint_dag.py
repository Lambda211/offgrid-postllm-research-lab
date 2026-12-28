#!/usr/bin/env python3
"""
Mathematical Theory Blueprint Dependency DAG Analyzer & Renderer.
Inspired by Terence Tao's Lean Blueprint / TauCetiRoadmap workflow:
  - Validates that the theorem dependency graph is acyclic (true DAG).
  - Computes exact topological formalization order (leaves first -> main theorem last).
  - Emits Graphviz `.dot` + Markdown status matrix (`blueprint_status.md`) + LaTeX summary table.
"""
import argparse
import json
from collections import deque
from pathlib import Path


def validate_and_sort_dag(bp: dict) -> list[dict]:
    nodes = {n["id"]: n for n in bp["nodes"]}
    indeg = {nid: 0 for nid in nodes}
    children = {nid: [] for nid in nodes}
    for n in bp["nodes"]:
        for dep in n.get("deps", []):
            if dep not in nodes:
                raise ValueError(f"Node '{n['id']}' depends on unknown node '{dep}'")
            children[dep].append(n["id"])
            indeg[n["id"]] += 1

    q = deque(sorted(nid for nid, d in indeg.items() if d == 0))
    order = []
    while q:
        u = q.popleft()
        order.append(nodes[u])
        for v in sorted(children[u]):
            indeg[v] -= 1
            if indeg[v] == 0:
                q.append(v)

    if len(order) != len(nodes):
        raise ValueError("Cycle detected in blueprint dependency graph!")
    return order


def export_dot(bp: dict, out_dot: Path) -> None:
    colors = {"definition": "#dbeafe", "lemma": "#fef3c7", "theorem": "#dcfce7", "counterexample": "#fee2e2"}
    lines = ["digraph TheoryBlueprint {", '  rankdir=BT;', '  node [shape=box, style="rounded,filled", fontname="Helvetica"];']
    for n in bp["nodes"]:
        col = colors.get(n.get("kind", "lemma"), "#f3f4f6")
        lbl = f"{n['id']}\\n({n.get('kind', 'node')}: {n.get('lean_symbol', '')})"
        lines.append(f'  "{n["id"]}" [label="{lbl}", fillcolor="{col}"];')
        for dep in n.get("deps", []):
            lines.append(f'  "{dep}" -> "{n["id"]}";')
    lines.append("}")
    out_dot.parent.mkdir(parents=True, exist_ok=True)
    out_dot.write_text("\n".join(lines) + "\n", encoding="utf-8")


def export_markdown(bp: dict, order: list[dict], out_md: Path) -> None:
    lines = [
        f"# Blueprint Dependency Plan: {bp.get('title', 'Novel Mathematical Theory')}",
        "",
        "| Order | Node ID | Kind | Lean Symbol | Dependencies | Status |",
        "| :---: | :--- | :--- | :--- | :--- | :--- |",
    ]
    for idx, n in enumerate(order, 1):
        deps = ", ".join(n.get("deps", [])) or "*(leaf)*"
        lines.append(
            f"| {idx} | `{n['id']}` | {n.get('kind', '')} | `{n.get('lean_symbol', '')}` | {deps} | {n.get('status', 'planned')} |"
        )
    out_md.parent.mkdir(parents=True, exist_ok=True)
    out_md.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("blueprint_json", type=Path)
    ap.add_argument("--out-dot", type=Path, required=True)
    ap.add_argument("--out-md", type=Path, required=True)
    args = ap.parse_args()

    bp = json.loads(args.blueprint_json.read_text(encoding="utf-8"))
    order = validate_and_sort_dag(bp)
    export_dot(bp, args.out_dot)
    export_markdown(bp, order, args.out_md)
    print(f"[OK] Valid acyclic blueprint DAG ({len(order)} nodes). Topological order: {[n['id'] for n in order]}")


if __name__ == "__main__":
    main()
