from __future__ import annotations

import argparse
import json
from typing import Any

from .clustering import cluster_station_anchors
from .config import PipelineConfig
from .crowdsourced_map_builder import build_crowdsourced_map_from_layout
from .dynamo_io import DynamoCrowdsourcingStore
from .graph_builder import build_station_graph
from .level_events import detect_level_events_and_anchors
from .models import AnchorObservation, LevelEvent, StationGraph
from .preprocess import group_chunks_into_traces, parse_timestamp_s, preprocess_trace


def process_station_chunks(
    station_id: str,
    chunks: list[dict[str, Any]],
    cfg: PipelineConfig,
    existing_version: int = 0,
) -> tuple[StationGraph | None, list[LevelEvent], list[AnchorObservation], float]:
    """
    Pure in-memory pipeline runner for one station: preprocesses traces, detects level events,
    clusters multi-user anchors, and builds the StationGraph. Returns (graph, events, anchors, max_ts).
    """
    code = station_id.strip().upper()
    traces = group_chunks_into_traces(chunks)
    traces = [t for t in traces if t.station_id == code]

    all_events: list[LevelEvent] = []
    all_anchors: list[AnchorObservation] = []
    max_ts = 0.0

    for ch in chunks:
        end_ts = parse_timestamp_s(ch.get("chunk_end")) or parse_timestamp_s(ch.get("uploaded_at")) or 0.0
        if end_ts > max_ts:
            max_ts = end_ts

    for trace in traces:
        processed = preprocess_trace(trace, cfg)
        if not processed:
            continue
        if processed[-1].timestamp_s > max_ts:
            max_ts = processed[-1].timestamp_s

        events, anchors = detect_level_events_and_anchors(trace, processed, cfg)
        all_events.extend(events)
        all_anchors.extend(anchors)

    if not all_anchors and not all_events:
        return None, all_events, all_anchors, max_ts

    nodes = cluster_station_anchors(code, all_anchors, cfg)
    distinct_users = {t.anonymous_user_id for t in traces if t.anonymous_user_id}
    graph = build_station_graph(
        station_id=code,
        nodes=nodes,
        events=all_events,
        anchors=all_anchors,
        cfg=cfg,
        version=existing_version + 1,
        trace_count=len(traces),
        user_count=len(distinct_users),
    )
    return graph, all_events, all_anchors, max_ts


def run_station_pipeline(
    station_id: str,
    cfg: PipelineConfig | None = None,
    store: DynamoCrowdsourcingStore | None = None,
) -> dict[str, Any]:
    cfg = cfg or PipelineConfig.from_env()
    store = store or DynamoCrowdsourcingStore(cfg)
    store.ensure_output_tables()

    code = station_id.strip().upper()
    watermark = store.get_watermark(code)
    new_chunks = store.load_telemetry_chunks_since(code, since_ts=watermark)
    if not new_chunks:
        return {
            "station_id": code,
            "chunks_processed": 0,
            "events_detected": 0,
            "nodes_built": 0,
            "watermark": watermark,
        }

    # Load full 7-day station window for stable clustering when new data arrives, while only
    # updating watermark & writing new events so reruns are idempotent.
    full_window_chunks = store.load_telemetry_chunks_since(code, since_ts=0.0)
    prev_layout = store.get_station_layout(code) or {}
    prev_version = int(prev_layout.get("version") or 0)

    graph, all_events, _, max_ts = process_station_chunks(
        station_id=code,
        chunks=full_window_chunks,
        cfg=cfg,
        existing_version=prev_version,
    )

    new_chunk_sessions = {str(c.get("session_id") or "") for c in new_chunks}
    new_events = [e for e in all_events if e.trace_id in new_chunk_sessions]
    store.save_level_events(new_events)

    nodes_count = 0
    crowdsourced_map_saved = False
    if graph is not None and graph.nodes:
        store.save_station_layout(graph)
        nodes_count = len(graph.nodes)
        cs_map = build_crowdsourced_map_from_layout(graph.to_dict())
        store.save_crowdsourced_map(cs_map)
        crowdsourced_map_saved = True

    if max_ts > watermark:
        store.set_watermark(code, max_ts)

    return {
        "station_id": code,
        "chunks_processed": len(new_chunks),
        "events_detected": len(new_events),
        "nodes_built": nodes_count,
        "crowdsourced_map_saved": crowdsourced_map_saved,
        "watermark": max(watermark, max_ts),
    }


def run_all_stations(
    stations: list[str] | None = None,
    cfg: PipelineConfig | None = None,
    store: DynamoCrowdsourcingStore | None = None,
) -> list[dict[str, Any]]:
    cfg = cfg or PipelineConfig.from_env()
    store = store or DynamoCrowdsourcingStore(cfg)
    store.ensure_output_tables()

    target_stations = (
        [s.strip().upper() for s in stations if s.strip()]
        if stations
        else store.discover_stations()
    )
    return [run_station_pipeline(st, cfg=cfg, store=store) for st in target_stations]


def main() -> None:
    parser = argparse.ArgumentParser(description="Run Fog Mode crowdsourced layout pipeline.")
    parser.add_argument(
        "--stations",
        nargs="*",
        help="Optional list of station codes (e.g. JTJ SBC). Omit to auto-discover from DynamoDB.",
    )
    args = parser.parse_args()
    results = run_all_stations(stations=args.stations)
    print(json.dumps({"results": results}, indent=2))


if __name__ == "__main__":
    main()
