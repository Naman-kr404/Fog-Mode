from __future__ import annotations

import json
from typing import Any

from .config import PipelineConfig
from .dynamo_io import DynamoCrowdsourcingStore
from .graph_builder import find_route_steps
from .models import GraphEdge, GraphNode, StationGraph
from .runner import run_all_stations


def lambda_pipeline_handler(event: dict[str, Any], _context: Any) -> dict[str, Any]:
    """AWS EventBridge / Lambda entry point for scheduled station layout generation."""
    stations = event.get("stations") if isinstance(event, dict) else None
    results = run_all_stations(stations=stations)
    return {"statusCode": 200, "results": results}


def lambda_api_handler(event: dict[str, Any], _context: Any) -> dict[str, Any]:
    """
    AWS API Gateway Lambda handler serving `GET /stations/{station_id}/layout`
    (read-only IAM role on `station_layouts`).
    """
    path_params = event.get("pathParameters") or {}
    query_params = event.get("queryStringParameters") or {}
    station_id = (path_params.get("station_id") or "").strip().upper()
    if not station_id:
        return {
            "statusCode": 400,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"error": "station_id is required"}),
        }

    cfg = PipelineConfig.from_env()
    store = DynamoCrowdsourcingStore(cfg)
    layout = store.get_station_layout(station_id)
    if not layout:
        return {
            "statusCode": 404,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"error": "station navigation layout not found"}),
        }

    target_pf = (query_params.get("platform") or "").strip()
    start_pf = (query_params.get("from_platform") or "").strip()
    if target_pf:
        graph = StationGraph(
            station_id=layout["station_id"],
            version=int(layout.get("version") or 1),
            updated_at=str(layout.get("updated_at") or ""),
            nodes=[GraphNode(**n) for n in layout.get("nodes", [])],
            edges=[GraphEdge(**e) for e in layout.get("edges", [])],
            platforms=layout.get("platforms", {}),
        )
        layout["route_steps"] = find_route_steps(graph, target_pf, start_platform=start_pf)

    return {
        "statusCode": 200,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(layout),
    }
