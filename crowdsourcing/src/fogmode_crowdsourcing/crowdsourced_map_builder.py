from __future__ import annotations

import argparse
import json
import math
from datetime import datetime, timezone
from typing import Any

from .config import PipelineConfig
from .dynamo_io import DynamoCrowdsourcingStore

PLATFORM_WIDTH = 340
PLATFORM_HEIGHT = 42
FOOTBRIDGE_WIDTH = 44
ENTRANCE_WIDTH = 120
ENTRANCE_HEIGHT = 32
DEFAULT_CANVAS_WIDTH = 720
DEFAULT_CANVAS_HEIGHT = 380


def build_crowdsourced_map_from_layout(
    layout: dict[str, Any],
    station_name: str = "",
) -> dict[str, Any]:
    """
    Converts a `station_layouts` navigation graph into a `crowdsourced_map` document
    matching the `station_map` visual schema while preserving real GPS coordinates:
      - Each platform's GPS center (lat, lon) acts as the center of a fixed-dimension rectangle.
      - Each footover bridge (or underpass) joins its connected platforms vertically and holds
        `coordinates`: one waypoint (platform_number, lat, lon, x, y) per joined platform.
    """
    station_code = str(layout.get("station_id") or layout.get("station_code") or "").strip().upper()
    if not station_code:
        raise ValueError("station_layouts item must contain station_id")

    nodes: list[dict[str, Any]] = list(layout.get("nodes") or [])
    edges: list[dict[str, Any]] = list(layout.get("edges") or [])
    platforms_index: dict[str, Any] = dict(layout.get("platforms") or {})

    by_id = {str(n.get("node_id")): n for n in nodes if n.get("node_id")}

    # 1. Resolve one representative center coordinate (lat, lon) per platform number.
    platform_entries: list[dict[str, Any]] = []
    seen_pf: set[str] = set()

    for pf_label, ref in sorted(platforms_index.items(), key=lambda kv: _platform_sort_key(kv[0])):
        acc_ids = list((ref or {}).get("access_node_ids") or [])
        board_ids = list((ref or {}).get("boarding_zone_node_ids") or [])
        chosen_nodes = [by_id[nid] for nid in acc_ids if nid in by_id]
        if not chosen_nodes:
            chosen_nodes = [by_id[nid] for nid in board_ids if nid in by_id]
        if not chosen_nodes:
            continue
        lat, lon, users, conf = _weighted_center(chosen_nodes)
        seen_pf.add(pf_label)
        platform_entries.append(
            {
                "platform_number": pf_label,
                "lat": round(lat, 6),
                "lon": round(lon, 6),
                "user_count": users,
                "confidence": conf,
                "node_ids": acc_ids + board_ids,
            }
        )

    # Also capture any platform_access node not listed under `platforms`.
    for n in nodes:
        if n.get("type") == "platform_access":
            pf_label = str(n.get("platform_label") or "").strip()
            if pf_label and pf_label not in seen_pf:
                seen_pf.add(pf_label)
                platform_entries.append(
                    {
                        "platform_number": pf_label,
                        "lat": round(float(n["lat"]), 6),
                        "lon": round(float(n["lon"]), 6),
                        "user_count": int(n.get("user_count") or 0),
                        "confidence": float(n.get("confidence") or 0.0),
                        "node_ids": [str(n.get("node_id"))],
                    }
                )

    platform_entries.sort(key=lambda e: _platform_sort_key(e["platform_number"]))

    crossings = [n for n in nodes if n.get("type") in ("bridge", "subway")]
    entrances = [n for n in nodes if n.get("type") == "entrance"]

    all_coords: list[tuple[float, float]] = [
        (float(p["lat"]), float(p["lon"])) for p in platform_entries
    ] + [
        (float(n["lat"]), float(n["lon"])) for n in crossings + entrances
    ]

    canvas_width = DEFAULT_CANVAS_WIDTH
    canvas_height = max(
        DEFAULT_CANVAS_HEIGHT,
        80 + len(platform_entries) * (PLATFORM_HEIGHT + 16),
    )

    # 2. Project GPS (lat, lon) to local canvas center coordinates (cx, cy).
    if all_coords:
        ref_lat = sum(c[0] for c in all_coords) / len(all_coords)
        ref_lon = sum(c[1] for c in all_coords) / len(all_coords)
    else:
        ref_lat, ref_lon = 0.0, 0.0

    def to_meters(lat: float, lon: float) -> tuple[float, float]:
        east = (lon - ref_lon) * math.cos(math.radians(ref_lat)) * 111320.0
        south = -(lat - ref_lat) * 111320.0
        return east, south

    projected_all = [to_meters(lat, lon) for lat, lon in all_coords] or [(0.0, 0.0)]
    min_x = min(p[0] for p in projected_all)
    max_x = max(p[0] for p in projected_all)
    min_y = min(p[1] for p in projected_all)
    max_y = max(p[1] for p in projected_all)
    span_x = max(1.0, max_x - min_x)
    span_y = max(1.0, max_y - min_y)

    min_cx = PLATFORM_WIDTH / 2.0 + 24.0
    max_cx = canvas_width - PLATFORM_WIDTH / 2.0 - 24.0
    min_cy = 55.0
    max_cy = canvas_height - 55.0

    def project_center(lat: float, lon: float) -> tuple[float, float]:
        ex, sy = to_meters(lat, lon)
        if max_x - min_x < 1.0:
            cx = canvas_width / 2.0
        else:
            cx = min_cx + ((ex - min_x) / span_x) * (max_cx - min_cx)
        if max_y - min_y < 1.0:
            cy = canvas_height / 2.0
        else:
            cy = min_cy + ((sy - min_y) / span_y) * (max_cy - min_cy)
        return cx, cy

    # 3. Position rectangular platforms centered on each platform's projected (lat, lon).
    blocks: list[dict[str, Any]] = []
    platform_blocks_by_num: dict[str, dict[str, Any]] = {}

    # Preserve projected vertical order while guaranteeing non-overlapping horizontal platform bands.
    projected_pfs = []
    for entry in platform_entries:
        cx, cy = project_center(entry["lat"], entry["lon"])
        projected_pfs.append((entry, cx, cy))
    projected_pfs.sort(key=lambda item: (item[2], _platform_sort_key(item[0]["platform_number"])))

    prev_cy: float | None = None
    min_vertical_step = PLATFORM_HEIGHT + 16.0
    for entry, cx, cy in projected_pfs:
        if prev_cy is not None and cy - prev_cy < min_vertical_step:
            cy = prev_cy + min_vertical_step
        prev_cy = cy

        x = round(cx - PLATFORM_WIDTH / 2.0)
        y = round(cy - PLATFORM_HEIGHT / 2.0)
        pf_num = entry["platform_number"]
        blk = {
            "id": f"cs-pf-{pf_num}",
            "kind": "platform",
            "platform_number": pf_num,
            "label": f"PF {pf_num}",
            "x": x,
            "y": y,
            "width": PLATFORM_WIDTH,
            "height": PLATFORM_HEIGHT,
            "lat": entry["lat"],
            "lon": entry["lon"],
            "user_count": entry["user_count"],
            "confidence": entry["confidence"],
        }
        blocks.append(blk)
        platform_blocks_by_num[pf_num] = blk

    if prev_cy is not None:
        canvas_height = max(canvas_height, int(math.ceil(prev_cy + PLATFORM_HEIGHT / 2.0 + 48)))

    # Helper: map node_id -> platform_number
    node_to_platform: dict[str, str] = {}
    for entry in platform_entries:
        for nid in entry["node_ids"]:
            node_to_platform[nid] = entry["platform_number"]

    # 4. Build footover bridge (and subway) blocks joining connected platforms,
    # storing ONE coordinate per joined platform inside `coordinates`.
    for idx, cr in enumerate(crossings, start=1):
        cr_id = str(cr.get("node_id") or f"cr_{idx}")
        cr_type = str(cr.get("type") or "bridge")
        cr_lat = round(float(cr["lat"]), 6)
        cr_lon = round(float(cr["lon"]), 6)
        cr_cx, _ = project_center(cr_lat, cr_lon)

        # Find all platforms connected to this crossing via graph edges
        connected_pfs: list[str] = []
        pf_access_coord_by_pf: dict[str, tuple[float, float]] = {}
        for edge in edges:
            other_id: str | None = None
            if edge.get("from_node") == cr_id:
                other_id = str(edge.get("to_node"))
            elif edge.get("to_node") == cr_id:
                other_id = str(edge.get("from_node"))
            if other_id and other_id in node_to_platform:
                pf_num = node_to_platform[other_id]
                if pf_num not in connected_pfs:
                    connected_pfs.append(pf_num)
                acc_node = by_id.get(other_id)
                if acc_node is not None:
                    pf_access_coord_by_pf[pf_num] = (
                        round(float(acc_node["lat"]), 6),
                        round(float(acc_node["lon"]), 6),
                    )

        if not connected_pfs:
            connected_pfs = [e["platform_number"] for e in platform_entries]

        connected_blocks = [
            platform_blocks_by_num[pf]
            for pf in connected_pfs
            if pf in platform_blocks_by_num
        ]
        connected_blocks.sort(key=lambda b: b["y"])

        if connected_blocks:
            top_y = connected_blocks[0]["y"] - 12
            bottom_y = connected_blocks[-1]["y"] + connected_blocks[-1]["height"] + 12
        else:
            top_y = 30
            bottom_y = canvas_height - 30

        bridge_x = round(
            max(16.0, min(canvas_width - FOOTBRIDGE_WIDTH - 16.0, cr_cx - FOOTBRIDGE_WIDTH / 2.0))
        )
        bridge_center_x = bridge_x + FOOTBRIDGE_WIDTH // 2

        bridge_coordinates: list[dict[str, Any]] = []
        for pblk in connected_blocks:
            pf_num = pblk["platform_number"]
            j_lat, j_lon = pf_access_coord_by_pf.get(
                pf_num, (pblk["lat"], pblk["lon"])
            )
            bridge_coordinates.append(
                {
                    "platform_number": pf_num,
                    "lat": j_lat,
                    "lon": j_lon,
                    "x": bridge_center_x,
                    "y": round(pblk["y"] + pblk["height"] / 2.0),
                }
            )

        kind = "footbridge" if cr_type == "bridge" else "underpass"
        label = "Foot Overbridge" if cr_type == "bridge" else "Subway / Underpass"
        blocks.append(
            {
                "id": f"cs-{cr_id}",
                "kind": kind,
                "platform_number": "FOB" if cr_type == "bridge" else "SUB",
                "label": label,
                "x": bridge_x,
                "y": top_y,
                "width": FOOTBRIDGE_WIDTH,
                "height": max(60, bottom_y - top_y),
                "lat": cr_lat,
                "lon": cr_lon,
                "user_count": int(cr.get("user_count") or 0),
                "confidence": float(cr.get("confidence") or 0.0),
                "coordinates": bridge_coordinates,
            }
        )

    # 5. Include entrance blocks with GPS coordinates.
    for idx, ent in enumerate(entrances, start=1):
        e_lat = round(float(ent["lat"]), 6)
        e_lon = round(float(ent["lon"]), 6)
        e_cx, e_cy = project_center(e_lat, e_lon)
        ex = round(max(12.0, min(canvas_width - ENTRANCE_WIDTH - 12.0, e_cx - ENTRANCE_WIDTH / 2.0)))
        ey = round(max(12.0, min(canvas_height - ENTRANCE_HEIGHT - 12.0, e_cy - ENTRANCE_HEIGHT / 2.0)))
        blocks.append(
            {
                "id": f"cs-ent-{idx}",
                "kind": "entrance",
                "platform_number": "ENT",
                "label": f"Entrance {idx}",
                "x": ex,
                "y": ey,
                "width": ENTRANCE_WIDTH,
                "height": ENTRANCE_HEIGHT,
                "lat": e_lat,
                "lon": e_lon,
                "user_count": int(ent.get("user_count") or 0),
                "confidence": float(ent.get("confidence") or 0.0),
            }
        )

    return {
        "station_code": station_code,
        "station_name": station_name or station_code,
        "canvas_width": canvas_width,
        "canvas_height": canvas_height,
        "notes": (
            f"Auto-generated from crowdsourced station_layouts "
            f"(v{layout.get('version', 1)}, {layout.get('user_count', 0)} users)."
        ),
        "source": "crowdsourced_station_layouts",
        "source_version": int(layout.get("version") or 1),
        "user_count": int(layout.get("user_count") or 0),
        "blocks": blocks,
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }


def generate_crowdsourced_maps_for_stations(
    stations: list[str] | None = None,
    cfg: PipelineConfig | None = None,
    store: DynamoCrowdsourcingStore | None = None,
) -> list[dict[str, Any]]:
    cfg = cfg or PipelineConfig.from_env()
    store = store or DynamoCrowdsourcingStore(cfg)
    store.ensure_output_tables()

    if stations:
        target_codes = [s.strip().upper() for s in stations if s.strip()]
    else:
        target_codes = store.list_navigation_layout_stations()

    results: list[dict[str, Any]] = []
    for code in target_codes:
        nav_layout = store.get_station_layout(code)
        if not nav_layout or not nav_layout.get("nodes"):
            continue
        cs_map = build_crowdsourced_map_from_layout(nav_layout)
        store.save_crowdsourced_map(cs_map)
        results.append(
            {
                "station_code": code,
                "table": cfg.crowdsourced_map_table,
                "blocks": len(cs_map["blocks"]),
                "source_version": cs_map["source_version"],
            }
        )
    return results


def _weighted_center(nodes: list[dict[str, Any]]) -> tuple[float, float, int, float]:
    weights = [max(1, int(n.get("user_count") or 1)) for n in nodes]
    w_sum = sum(weights)
    lat = sum(float(n["lat"]) * w for n, w in zip(nodes, weights)) / w_sum
    lon = sum(float(n["lon"]) * w for n, w in zip(nodes, weights)) / w_sum
    max_users = max(int(n.get("user_count") or 0) for n in nodes)
    avg_conf = round(sum(float(n.get("confidence") or 0.0) for n in nodes) / len(nodes), 3)
    return lat, lon, max_users, avg_conf


def _platform_sort_key(label: str) -> tuple[int, int, str]:
    clean = str(label).strip()
    digits = "".join(ch for ch in clean if ch.isdigit())
    if digits:
        return (0, int(digits), clean)
    return (1, 0, clean)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Build crowdsourced_map items from station_layouts in DynamoDB."
    )
    parser.add_argument(
        "--stations",
        nargs="*",
        help="Optional station codes (e.g. JTJ SBC). Omit to convert all station_layouts rows.",
    )
    args = parser.parse_args()
    res = generate_crowdsourced_maps_for_stations(stations=args.stations)
    print(json.dumps({"results": res}, indent=2))


if __name__ == "__main__":
    main()
