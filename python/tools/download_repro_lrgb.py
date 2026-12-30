#!/usr/bin/env python3
"""Pre-download Long Range Graph Benchmark (LRGB) datasets onto bulk HDD via PyTorch Geometric."""
import os
import sys
from torch_geometric.datasets import LRGBDataset


def main() -> None:
    root = sys.argv[1] if len(sys.argv) > 1 else os.environ.get(
        "LRGB_ROOT",
        "/mnt/lab-hdd/lab-data/datasets/11_repro_labs/03_algo_graphs/LRGB",
    )
    for name in ["PascalVOC-SP", "COCO-SP", "PCQM-Contact", "Peptides-func", "Peptides-struct"]:
        for split in ["train", "val", "test"]:
            print(f"    Caching LRGB {name} ({split}) -> {root}", flush=True)
            LRGBDataset(root=root, name=name, split=split)


if __name__ == "__main__":
    main()
