#!/usr/bin/env python3
"""Pre-download core 1M state + visual OGBench datasets onto bulk HDD."""
import os
import sys
import ogbench

DATASET_NAMES = [
    "pointmaze-medium-navigate-v0",
    "pointmaze-large-navigate-v0",
    "pointmaze-giant-navigate-v0",
    "antmaze-medium-navigate-v0",
    "antmaze-large-navigate-v0",
    "antmaze-giant-navigate-v0",
    "antmaze-teleport-navigate-v0",
    "humanoidmaze-medium-navigate-v0",
    "humanoidmaze-large-navigate-v0",
    "antsoccer-arena-navigate-v0",
    "antsoccer-medium-navigate-v0",
    "cube-single-play-v0",
    "cube-double-play-v0",
    "cube-triple-play-v0",
    "scene-play-v0",
    "puzzle-3x3-play-v0",
    "puzzle-4x4-play-v0",
    "visual-cube-single-play-v0",
    "visual-scene-play-v0",
    "visual-puzzle-3x3-play-v0",
    "powderworld-easy-play-v0",
    "powderworld-medium-play-v0",
    "powderworld-hard-play-v0",
]


def main() -> None:
    target = sys.argv[1] if len(sys.argv) > 1 else os.environ.get(
        "OGBENCH_DATA_DIR",
        "/mnt/lab-hdd/lab-data/datasets/11_repro_labs/04_rl_world_models/ogbench_data",
    )
    print(f"    Downloading {len(DATASET_NAMES)} core OGBench datasets -> {target}", flush=True)
    ogbench.download_datasets(DATASET_NAMES, dataset_dir=target)


if __name__ == "__main__":
    main()
