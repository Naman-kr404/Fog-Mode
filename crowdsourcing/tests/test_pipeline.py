from __future__ import annotations

import math
from dataclasses import replace
from datetime import datetime, timedelta, timezone
from decimal import Decimal

from fogmode_crowdsourcing.config import PipelineConfig
from fogmode_crowdsourcing.dynamo_io import DynamoCrowdsourcingStore, to_dynamodb_safe
from fogmode_crowdsourcing.graph_builder import find_route_steps
from fogmode_crowdsourcing.inspect_input_table import decimal_to_native
from fogmode_crowdsourcing.runner import process_station_chunks, run_station_pipeline


def _alt_to_hpa(delta_alt_m: float, p0: float = 970.0) -> float:
    return p0 * math.pow(1.0 - delta_alt_m / 44330.0, 5.255)


def _make_departing_trace(
    station_code: str,
    user_id: str,
    session_id: str,
    base_time: datetime,
    platform: str = "3",
    lat_offset: float = 0.0,
    lon_offset: float = 0.0,
    include_spike: bool = False,
) -> list[dict]:
    """
    Simulates a 95-second trace from Entrance -> PF 1 -> FOB (+7.8m) -> PF 3 -> Boarding Zone (train >5 m/s).
    """
    samples = []
    # Origin near entrance: 12.5690, 78.5730
    lat0 = 12.5690 + lat_offset
    lon0 = 78.5730 + lon_offset

    for sec in range(95):
        t = base_time + timedelta(seconds=sec)
        alt = 0.0
        speed = 1.2
        lat = lat0
        lon = lon0 + (sec * 0.000008)

        if sec < 15:
            # Walk across entrance -> PF 1 (flat)
            alt = 0.1 * ((sec % 3) - 1)
        elif 15 <= sec < 30:
            # Climb FOB stairs (+7.8 m over 15s)
            frac = (sec - 15) / 15.0
            alt = 7.8 * frac
        elif 30 <= sec < 48:
            # Walk across bridge (flat at ~7.8 m)
            alt = 7.8 + (0.15 if sec % 2 == 0 else -0.15)
        elif 48 <= sec < 63:
            # Descend stairs to Platform 3 (-7.8 m over 15s)
            frac = (sec - 48) / 15.0
            alt = 7.8 * (1.0 - frac)
        elif 63 <= sec < 80:
            # Wait / walk slowly on Platform 3 (persistence >= 10s!)
            alt = 0.0
            speed = 0.2 if sec < 77 else 0.8
            lat = 12.5692 + lat_offset
            lon = 78.5735 + lon_offset
            if include_spike and sec == 70:
                # Passing-train 1-second pressure spike should be smoothed/ignored
                alt = 6.5
        else:
            # Train departs -> sustained speed >= 5.0 m/s
            alt = 0.0
            speed = 7.5
            lat = 12.5692 + lat_offset
            lon = 78.5740 + lon_offset + ((sec - 80) * 0.00006)

        samples.append(
            {
                "recorded_at": t.isoformat(),
                "latitude": lat,
                "longitude": lon,
                "accuracy_meters": 6.0,
                "speed_mps": speed,
                "pressure_hpa": _alt_to_hpa(alt),
                "barometer_present": True,
            }
        )

    return [
        {
            "station_date_key": f"{station_code}#{base_time.strftime('%Y-%m-%d')}",
            "chunk_id": f"{int(base_time.timestamp() * 1000)}#{session_id}",
            "station_code": station_code,
            "session_id": session_id,
            "anonymous_user_id": user_id,
            "train_number": "12610",
            "platform_scheduled": platform,
            "direction": "departing",
            "chunk_start": base_time.isoformat(),
            "chunk_end": (base_time + timedelta(seconds=94)).isoformat(),
            "samples": samples,
        }
    ]


def _make_subway_trace(
    station_code: str,
    user_id: str,
    session_id: str,
    base_time: datetime,
    platform: str = "4",
) -> list[dict]:
    samples = []
    for sec in range(85):
        t = base_time + timedelta(seconds=sec)
        alt = 0.0
        speed = 1.1
        lat = 12.5695
        lon = 78.5732 + (sec * 0.000006)

        if 10 <= sec < 22:
            alt = -6.0 * ((sec - 10) / 12.0)
        elif 22 <= sec < 40:
            alt = -6.0
        elif 40 <= sec < 52:
            alt = -6.0 * (1.0 - (sec - 40) / 12.0)
        elif sec >= 70:
            speed = 6.5

        samples.append(
            {
                "recorded_at": t.isoformat(),
                "latitude": lat,
                "longitude": lon,
                "accuracy_meters": 7.0,
                "speed_mps": speed,
                "pressure_hpa": _alt_to_hpa(alt),
                "barometer_present": True,
            }
        )

    return [
        {
            "station_date_key": f"{station_code}#{base_time.strftime('%Y-%m-%d')}",
            "chunk_id": f"{int(base_time.timestamp() * 1000)}#{session_id}",
            "station_code": station_code,
            "session_id": session_id,
            "anonymous_user_id": user_id,
            "platform_scheduled": platform,
            "direction": "departing",
            "chunk_start": base_time.isoformat(),
            "chunk_end": (base_time + timedelta(seconds=84)).isoformat(),
            "samples": samples,
        }
    ]


def test_decimal_conversion_roundtrip():
    raw = {"a": Decimal("12.5"), "b": Decimal("7"), "c": [{"d": Decimal("0.25")}]}
    native = decimal_to_native(raw)
    assert native == {"a": 12.5, "b": 7, "c": [{"d": 0.25}]}
    back = to_dynamodb_safe(native)
    assert isinstance(back["a"], Decimal)
    assert isinstance(back["c"][0]["d"], Decimal)


def test_fob_detection_clustering_and_route_generation():
    cfg = replace(PipelineConfig.from_env(), min_independent_users=3)
    base = datetime(2026, 12, 19, 10, 0, 0, tzinfo=timezone.utc)

    chunks = []
    # 4 independent users walking Entrance -> PF 1 -> FOB -> PF 3 -> Train
    for idx in range(4):
        chunks.extend(
            _make_departing_trace(
                station_code="JTJ",
                user_id=f"user-{idx}",
                session_id=f"sess-{idx}",
                base_time=base + timedelta(minutes=idx * 5),
                platform="3",
                lat_offset=idx * 0.00001,
                lon_offset=idx * 0.00001,
                include_spike=(idx == 0),
            )
        )

    graph, events, _, _ = process_station_chunks("JTJ", chunks, cfg)
    assert graph is not None
    assert len(events) == 8  # 4 traces * (1 up + 1 down)
    assert all(ev.structure_kind == "bridge" for ev in events)

    node_types = {n.type for n in graph.nodes}
    assert {"entrance", "bridge", "platform_access", "boarding_zone"}.issubset(node_types)
    assert "3" in graph.platforms
    assert len(graph.platforms["3"]["access_node_ids"]) >= 1
    assert len(graph.platforms["3"]["boarding_zone_node_ids"]) >= 1

    steps = find_route_steps(graph, target_platform="3")
    assert len(steps) >= 2
    instructions = " -> ".join(s["instruction"] for s in steps)
    assert "footover bridge" in instructions.lower()
    assert "platform 3" in instructions.lower()


def test_subway_pattern_detected():
    cfg = replace(PipelineConfig.from_env(), min_independent_users=3)
    base = datetime(2026, 12, 19, 12, 0, 0, tzinfo=timezone.utc)
    chunks = []
    for idx in range(3):
        chunks.extend(
            _make_subway_trace(
                station_code="MAS",
                user_id=f"sub-user-{idx}",
                session_id=f"sub-sess-{idx}",
                base_time=base + timedelta(minutes=idx * 3),
                platform="4",
            )
        )

    graph, events, _, _ = process_station_chunks("MAS", chunks, cfg)
    assert graph is not None
    assert any(ev.structure_kind == "subway" for ev in events)
    assert any(n.type == "subway" for n in graph.nodes)


def test_requires_minimum_independent_users_majority_vote():
    cfg = replace(PipelineConfig.from_env(), min_independent_users=3)
    base = datetime(2026, 12, 19, 10, 0, 0, tzinfo=timezone.utc)

    # Same single user walks 4 times -> only 1 distinct anonymous_user_id (< 3)
    chunks = []
    for idx in range(4):
        chunks.extend(
            _make_departing_trace(
                station_code="JTJ",
                user_id="same-user-only",
                session_id=f"sess-{idx}",
                base_time=base + timedelta(minutes=idx * 5),
                platform="3",
            )
        )

    graph, _, _, _ = process_station_chunks("JTJ", chunks, cfg)
    assert graph is not None
    assert graph.nodes == []


class _FakeTable:
    def __init__(self, key_fields: list[str]):
        self.key_fields = key_fields
        self.items: dict[tuple, dict] = {}

    def put_item(self, Item: dict):
        key = tuple(Item[k] for k in self.key_fields)
        self.items[key] = Item

    def get_item(self, Key: dict):
        key = tuple(Key[k] for k in self.key_fields)
        it = self.items.get(key)
        return {"Item": it} if it else {}

    def query(self, **kwargs):
        pk = kwargs["ExpressionAttributeValues"][":pk"]
        matched = [v for v in self.items.values() if v.get("station_date_key") == pk]
        return {"Items": matched}

    def scan(self, **_kwargs):
        return {"Items": list(self.items.values())}


class _FakeClient:
    def describe_table(self, TableName: str):
        return {"Table": {"TableStatus": "ACTIVE"}}


class _FakeResource:
    def __init__(self):
        self.tables = {
            "station_telemetry": _FakeTable(["station_date_key", "chunk_id"]),
            "station_layouts": _FakeTable(["station_id"]),
            "level_events": _FakeTable(["station_id", "trace_event_id"]),
            "processing_state": _FakeTable(["station_id"]),
            "crowdsourced_map": _FakeTable(["station_code"]),
        }

    def Table(self, name: str):
        return self.tables[name]


def test_incremental_watermark_prevents_reprocessing():
    cfg = replace(PipelineConfig.from_env(), min_independent_users=3)
    res = _FakeResource()
    store = DynamoCrowdsourcingStore(cfg, client=_FakeClient(), resource=res)

    now = datetime.now(timezone.utc).replace(microsecond=0) - timedelta(hours=1)
    telemetry_tbl = res.Table("station_telemetry")
    for idx in range(3):
        for ch in _make_departing_trace(
            station_code="SBC",
            user_id=f"u-{idx}",
            session_id=f"s-{idx}",
            base_time=now + timedelta(minutes=idx * 2),
            platform="2",
        ):
            telemetry_tbl.put_item(to_dynamodb_safe(ch))

    first_run = run_station_pipeline("SBC", cfg=cfg, store=store)
    assert first_run["chunks_processed"] == 3
    assert first_run["events_detected"] == 6
    assert first_run["nodes_built"] >= 3

    # Second run with no new chunks skips reprocessing due to watermark
    second_run = run_station_pipeline("SBC", cfg=cfg, store=store)
    assert second_run["chunks_processed"] == 0
    assert second_run["events_detected"] == 0
