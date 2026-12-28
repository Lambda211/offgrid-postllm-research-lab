"""
IMMUTABLE EVALUATION HARNESS — Lab 04:
  Track A: Circular Skip Link (CSL) 4-regular combinatorial graphs (provably indistinguishable
           by 1-WL MPNNs/GIN, separated by Random-Walk / Laplacian spectral features).
  Track B: Exact Discrete Gauss-Bonnet & Euler Characteristic Verification on 3D Meshes.
DO NOT EDIT WHILE TUNING MODELS.
"""
import math
import numpy as np


def generate_csl_dataset(
    n_nodes: int = 41,
    skip_lengths: tuple[int, ...] = (2, 3, 4, 5, 6, 9, 11, 12, 13, 16),
    graphs_per_class: int = 12,
    seed: int = 0,
) -> list[dict]:
    rng = np.random.default_rng(seed)
    dataset = []
    for cls_idx, R in enumerate(skip_lengths):
        for _ in range(graphs_per_class):
            A = np.zeros((n_nodes, n_nodes), dtype=np.float32)
            for u in range(n_nodes):
                for step in (1, -1, R, -R):
                    v = (u + step) % n_nodes
                    A[u, v] = 1.0
            perm = rng.permutation(n_nodes)
            A = A[perm][:, perm]
            dataset.append({"adj": A, "label": cls_idx, "skip_R": R})
    rng.shuffle(dataset)
    return dataset


def verify_discrete_gauss_bonnet(vertices: np.ndarray, faces: np.ndarray) -> dict[str, float]:
    V = len(vertices)
    F_cnt = len(faces)
    edges = set()
    angle_sum = np.zeros(V, dtype=np.float64)

    for tri in faces:
        i, j, k = int(tri[0]), int(tri[1]), int(tri[2])
        for a, b in ((i, j), (j, k), (k, i)):
            edges.add((min(a, b), max(a, b)))
        pts = vertices[[i, j, k]]
        for local_idx, v_idx in enumerate((i, j, k)):
            p0 = pts[local_idx]
            p1 = pts[(local_idx + 1) % 3] - p0
            p2 = pts[(local_idx + 2) % 3] - p0
            denom = float(np.linalg.norm(p1) * np.linalg.norm(p2))
            cos_th = float(np.dot(p1, p2)) / denom if denom > 0.0 else 0.0
            angle_sum[v_idx] += math.acos(float(np.clip(cos_th, -1.0, 1.0)))

    E = len(edges)
    chi = V - E + F_cnt
    genus = int(round(1.0 - chi / 2.0))
    total_curvature = float(np.sum(2.0 * math.pi - angle_sum))
    gb_error = abs(total_curvature - 2.0 * math.pi * chi)
    return {"V": V, "E": E, "F": F_cnt, "chi": chi, "genus": genus, "gb_error": gb_error}
