from __future__ import annotations

from collections import defaultdict, deque
from datetime import datetime, timezone

from .config import PipelineConfig
from .models import AnchorObservation, GraphEdge, GraphNode, LevelEvent, StationGraph
from .preprocess import haversine_m


def build_station_graph(
    station_id: str,
    nodes: list[GraphNode],
    events: list[LevelEvent],
    anchors: list[AnchorObservation],
    cfg: PipelineConfig,
    version: int = 1,
    trace_count: int = 0,
    user_count: int = 0,
) -> StationGraph:
    """
    Constructs walking & vertical-transition edges between clustered nodes and indexes
    platform access & boarding zones for fast lookup by the Flutter app.
    """
    typical_climb_m = _median_bridge_height(events, default=7.5)
    edges: list[GraphEdge] = []
    seen_pairs: set[tuple[str, str]] = set()

    def add_edge(a: GraphNode, b: GraphNode, level_change_m: float) -> None:
        if a.node_id == b.node_id or (a.node_id, b.node_id) in seen_pairs:
            return
        dist = round(haversine_m(a.lat, a.lon, b.lat, b.lon), 1)
        edges.append(
            GraphEdge(
                from_node=a.node_id,
                to_node=b.node_id,
                distance_m=dist,
                level_change_m=round(level_change_m, 1),
            )
        )
        seen_pairs.add((a.node_id, b.node_id))

    entrances = [n for n in nodes if n.type == "entrance"]
    crossings = [n for n in nodes if n.type in ("bridge", "subway")]
    accesses = [n for n in nodes if n.type == "platform_access"]
    boardings = [n for n in nodes if n.type == "boarding_zone"]

    # Connect entrances to ground-level Platform 1 access (if present) and to bridges/subways.
    ground_accesses = [a for a in accesses if a.platform_label == "1"]
    for ent in entrances:
        if ground_accesses:
            nearest_pf1 = min(ground_accesses, key=lambda a: haversine_m(ent.lat, ent.lon, a.lat, a.lon))
            add_edge(ent, nearest_pf1, 0.0)
            add_edge(nearest_pf1, ent, 0.0)
        if crossings:
            nearest_cr = min(crossings, key=lambda c: haversine_m(ent.lat, ent.lon, c.lat, c.lon))
            dz = typical_climb_m if nearest_cr.type == "bridge" else -typical_climb_m
            add_edge(ent, nearest_cr, dz)
            add_edge(nearest_cr, ent, -dz)
        elif not ground_accesses and accesses:
            nearest_acc = min(accesses, key=lambda a: haversine_m(ent.lat, ent.lon, a.lat, a.lon))
            add_edge(ent, nearest_acc, 0.0)
            add_edge(nearest_acc, ent, 0.0)

    # Connect each crossing (bridge/subway) to nearby platform access nodes within max_graph_edge_distance_m.
    for cr in crossings:
        dz_up = typical_climb_m if cr.type == "bridge" else -typical_climb_m
        for acc in accesses:
            dist = haversine_m(cr.lat, cr.lon, acc.lat, acc.lon)
            if dist <= cfg.max_graph_edge_distance_m:
                add_edge(acc, cr, dz_up)
                add_edge(cr, acc, -dz_up)

    # Connect sibling crossings if multi-FOB station
    for i, c1 in enumerate(crossings):
        for c2 in crossings[i + 1 :]:
            if haversine_m(c1.lat, c1.lon, c2.lat, c2.lon) <= cfg.max_graph_edge_distance_m:
                add_edge(c1, c2, 0.0)
                add_edge(c2, c1, 0.0)

    # Connect platform access nodes to matching platform boarding zones.
    for bd in boardings:
        same_pf = [a for a in accesses if a.platform_label == bd.platform_label]
        candidates = same_pf if same_pf else accesses
        if candidates:
            nearest_acc = min(candidates, key=lambda a: haversine_m(bd.lat, bd.lon, a.lat, a.lon))
            add_edge(nearest_acc, bd, 0.0)
            add_edge(bd, nearest_acc, 0.0)

    # Index platforms -> {access_node_ids, boarding_zone_node_ids}
    platforms: dict[str, dict[str, list[str]]] = defaultdict(
        lambda: {"access_node_ids": [], "boarding_zone_node_ids": []}
    )
    for n in accesses:
        label = n.platform_label or "unknown"
        platforms[label]["access_node_ids"].append(n.node_id)
    for n in boardings:
        label = n.platform_label or "unknown"
        platforms[label]["boarding_zone_node_ids"].append(n.node_id)

    return StationGraph(
        station_id=station_id,
        version=version,
        updated_at=datetime.now(timezone.utc).isoformat(),
        nodes=nodes,
        edges=edges,
        platforms=dict(platforms),
        trace_count=trace_count,
        user_count=user_count,
    )


def find_route_steps(graph: StationGraph, target_platform: str, start_platform: str = "") -> list[dict]:
    """Computes human-readable step sequence along the station graph to [target_platform]."""
    target_ids = set(graph.platforms.get(target_platform, {}).get("access_node_ids", []))
    if not target_ids:
        return []

    node_by_id = {n.node_id: n for n in graph.nodes}
    adj: dict[str, list[GraphEdge]] = defaultdict(list)
    for e in graph.edges:
        adj[e.from_node].append(e)

    start_nodes: list[GraphNode] = []
    if start_platform:
        for nid in graph.platforms.get(start_platform, {}).get("access_node_ids", []):
            if nid in node_by_id:
                start_nodes.append(node_by_id[nid])
    if not start_nodes:
        start_nodes = [n for n in graph.nodes if n.type == "entrance"]
    if not start_nodes:
        start_nodes = [n for n in graph.nodes if n.type == "platform_access" and n.node_id not in target_ids]
    if not start_nodes:
        return [
            {
                "node_id": nid,
                "type": node_by_id[nid].type,
                "instruction": f"Proceed to Platform {target_platform}",
                "distance_m": 0.0,
                "level_change_m": 0.0,
            }
            for nid in target_ids
            if nid in node_by_id
        ]

    # BFS shortest path from start_nodes to target_ids
    q: deque[list[GraphEdge]] = deque()
    visited = set()
    for sn in start_nodes:
        visited.add(sn.node_id)
        for edge in adj.get(sn.node_id, []):
            q.append([edge])

    best_path: list[GraphEdge] = []
    while q:
        path = q.popleft()
        cur_id = path[-1].to_node
        if cur_id in target_ids:
            best_path = path
            break
        if cur_id in visited:
            continue
        visited.add(cur_id)
        for edge in adj.get(cur_id, []):
            if edge.to_node not in visited:
                q.append([*path, edge])

    steps: list[dict] = []
    for edge in best_path:
        to_node = node_by_id.get(edge.to_node)
        if not to_node:
            continue
        if to_node.type == "bridge":
            instr = f"Climb footover bridge (~+{abs(edge.level_change_m):.1f} m)"
        elif to_node.type == "subway":
            instr = f"Take underpass / subway (~-{abs(edge.level_change_m):.1f} m)"
        elif to_node.type == "platform_access":
            pf = to_node.platform_label or target_platform
            if edge.level_change_m < -1.0:
                instr = f"Descend stairs (~{edge.level_change_m:.1f} m) to Platform {pf}"
            else:
                instr = f"Walk {edge.distance_m:.0f} m to Platform {pf}"
        else:
            instr = f"Walk {edge.distance_m:.0f} m"
        steps.append(
            {
                "node_id": to_node.node_id,
                "type": to_node.type,
                "instruction": instr,
                "distance_m": edge.distance_m,
                "level_change_m": edge.level_change_m,
            }
        )
    return steps


def _median_bridge_height(events: list[LevelEvent], default: float = 7.5) -> float:
    mags = [e.magnitude_m for e in events if e.structure_kind in ("bridge", "subway") and e.magnitude_m > 0]
    if not mags:
        return default
    mags.sort()
    return float(mags[len(mags) // 2])
