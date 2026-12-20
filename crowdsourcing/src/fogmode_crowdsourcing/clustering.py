from __future__ import annotations

import math
from collections import Counter, defaultdict

from .config import PipelineConfig
from .models import AnchorObservation, GraphNode
from .preprocess import haversine_m


def cluster_station_anchors(
    station_id: str,
    anchors: list[AnchorObservation],
    cfg: PipelineConfig,
) -> list[GraphNode]:
    """
    Runs accuracy-weighted DBSCAN per node_type around [station_id], enforcing a minimum
    number of independent users (majority vote) before accepting a layout node.
    """
    by_type: dict[str, list[AnchorObservation]] = defaultdict(list)
    for anc in anchors:
        if anc.station_id == station_id:
            by_type[anc.node_type].append(anc)

    nodes: list[GraphNode] = []
    counters: dict[str, int] = defaultdict(int)

    for node_type in ("entrance", "platform_access", "bridge", "subway", "boarding_zone"):
        group = by_type.get(node_type, [])
        if not group:
            continue

        clusters = _dbscan(group, eps_m=cfg.dbscan_radius_m, min_pts=cfg.min_independent_users)
        for cluster_pts in clusters:
            unique_users = {p.anonymous_user_id for p in cluster_pts if p.anonymous_user_id}
            user_count = len(unique_users)
            if user_count < cfg.min_independent_users:
                continue

            # Accuracy-weighted spatial centroid
            weights = [1.0 / max(1.0, p.accuracy_m) ** 2 for p in cluster_pts]
            w_sum = sum(weights)
            lat = sum(p.lat * w for p, w in zip(cluster_pts, weights)) / w_sum
            lon = sum(p.lon * w for p, w in zip(cluster_pts, weights)) / w_sum

            labels = [p.platform_label for p in cluster_pts if p.platform_label]
            platform_label = ""
            majority_ratio = 1.0
            if labels:
                counts = Counter(labels)
                platform_label, top_count = counts.most_common(1)[0]
                majority_ratio = top_count / len(labels)

            support_factor = min(1.0, user_count / max(cfg.min_independent_users + 2, 5))
            confidence = round(0.5 * support_factor + 0.5 * majority_ratio, 3)

            counters[node_type] += 1
            node_id = _format_node_id(node_type, platform_label, counters[node_type])
            nodes.append(
                GraphNode(
                    node_id=node_id,
                    type=node_type,
                    lat=round(lat, 6),
                    lon=round(lon, 6),
                    platform_label=platform_label,
                    user_count=user_count,
                    confidence=confidence,
                )
            )

    return nodes


def _format_node_id(node_type: str, platform_label: str, idx: int) -> str:
    if node_type == "entrance":
        return f"ent_{idx}"
    if node_type == "platform_access":
        return f"pf_{platform_label or idx}_acc_{idx}"
    if node_type == "bridge":
        return f"bridge_{idx}"
    if node_type == "subway":
        return f"subway_{idx}"
    if node_type == "boarding_zone":
        return f"pf_{platform_label or idx}_board_{idx}"
    return f"{node_type}_{idx}"


def _dbscan(
    points: list[AnchorObservation],
    eps_m: float,
    min_pts: int,
) -> list[list[AnchorObservation]]:
    n = len(points)
    visited = [False] * n
    assigned = [False] * n
    clusters: list[list[AnchorObservation]] = []

    def region_query(idx: int) -> list[int]:
        p = points[idx]
        neighbors: list[int] = []
        for j, q in enumerate(points):
            if haversine_m(p.lat, p.lon, q.lat, q.lon) <= eps_m:
                neighbors.append(j)
        return neighbors

    for i in range(n):
        if visited[i]:
            continue
        visited[i] = True
        neighbors = region_query(i)
        distinct_users = {points[k].anonymous_user_id for k in neighbors}
        if len(distinct_users) < min_pts and len(neighbors) < min_pts:
            continue

        cluster: list[AnchorObservation] = []
        queue = list(neighbors)
        while queue:
            j = queue.pop(0)
            if not visited[j]:
                visited[j] = True
                j_neighbors = region_query(j)
                if len(j_neighbors) >= min_pts:
                    for nb in j_neighbors:
                        if nb not in queue:
                            queue.append(nb)
            if not assigned[j]:
                assigned[j] = True
                cluster.append(points[j])
        if cluster:
            clusters.append(cluster)

    return clusters
