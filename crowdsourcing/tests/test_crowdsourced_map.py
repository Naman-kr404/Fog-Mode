from __future__ import annotations

from fogmode_crowdsourcing.config import PipelineConfig
from fogmode_crowdsourcing.crowdsourced_map_builder import (
    FOOTBRIDGE_WIDTH,
    PLATFORM_HEIGHT,
    PLATFORM_WIDTH,
    build_crowdsourced_map_from_layout,
    generate_crowdsourced_maps_for_stations,
)
from fogmode_crowdsourcing.dynamo_io import DynamoCrowdsourcingStore, to_dynamodb_safe


def test_build_crowdsourced_map_centers_platforms_and_joins_with_fob_coordinates():
    sample_layout = {
        "station_id": "JTJ",
        "version": 3,
        "updated_at": "2026-12-20T12:00:00Z",
        "trace_count": 12,
        "user_count": 5,
        "nodes": [
            {
                "node_id": "ent_1",
                "type": "entrance",
                "lat": 7.8895,
                "lon": 9.0695,
                "platform_label": "",
                "user_count": 5,
                "confidence": 0.9,
            },
            {
                "node_id": "pf_1_acc_1",
                "type": "platform_access",
                "lat": 7.89,
                "lon": 9.07,
                "platform_label": "1",
                "user_count": 5,
                "confidence": 0.95,
            },
            {
                "node_id": "pf_3_acc_1",
                "type": "platform_access",
                "lat": 7.8904,
                "lon": 9.0702,
                "platform_label": "3",
                "user_count": 4,
                "confidence": 0.9,
            },
            {
                "node_id": "pf_5_acc_1",
                "type": "platform_access",
                "lat": 7.8908,
                "lon": 9.0703,
                "platform_label": "5",
                "user_count": 4,
                "confidence": 0.88,
            },
            {
                "node_id": "bridge_1",
                "type": "bridge",
                "lat": 7.8904,
                "lon": 9.0701,
                "platform_label": "",
                "user_count": 5,
                "confidence": 0.95,
            },
        ],
        "edges": [
            {"from_node": "pf_1_acc_1", "to_node": "bridge_1", "distance_m": 20, "level_change_m": 7.5},
            {"from_node": "bridge_1", "to_node": "pf_3_acc_1", "distance_m": 25, "level_change_m": -7.5},
            {"from_node": "bridge_1", "to_node": "pf_5_acc_1", "distance_m": 48, "level_change_m": -7.5},
        ],
        "platforms": {
            "1": {"access_node_ids": ["pf_1_acc_1"], "boarding_zone_node_ids": []},
            "3": {"access_node_ids": ["pf_3_acc_1"], "boarding_zone_node_ids": []},
            "5": {"access_node_ids": ["pf_5_acc_1"], "boarding_zone_node_ids": []},
        },
    }

    cs_map = build_crowdsourced_map_from_layout(sample_layout, station_name="Jolarpettai Junction")
    assert cs_map["station_code"] == "JTJ"
    assert cs_map["source"] == "crowdsourced_station_layouts"
    assert cs_map["canvas_width"] == 720

    blocks = cs_map["blocks"]
    pf_blocks = {b["platform_number"]: b for b in blocks if b["kind"] == "platform"}
    assert set(pf_blocks.keys()) == {"1", "3", "5"}

    # Platform 1 sits with fixed dimensions and its GPS coordinate (7.89, 9.07) as center
    pf1 = pf_blocks["1"]
    assert pf1["width"] == PLATFORM_WIDTH
    assert pf1["height"] == PLATFORM_HEIGHT
    assert pf1["lat"] == 7.89
    assert pf1["lon"] == 9.07

    # Footover bridge joins all 3 platforms vertically and has 3 coordinates (1 per platform)
    fob_blocks = [b for b in blocks if b["kind"] == "footbridge"]
    assert len(fob_blocks) == 1
    fob = fob_blocks[0]
    assert fob["width"] == FOOTBRIDGE_WIDTH
    assert len(fob["coordinates"]) == 3
    coord_platforms = {c["platform_number"] for c in fob["coordinates"]}
    assert coord_platforms == {"1", "3", "5"}

    # Bridge rectangle spans vertically across all joined platforms
    top_pf_y = min(b["y"] for b in pf_blocks.values())
    bot_pf_y = max(b["y"] + b["height"] for b in pf_blocks.values())
    assert fob["y"] <= top_pf_y
    assert fob["y"] + fob["height"] >= bot_pf_y


class _FakeTable:
    def __init__(self, key_field: str):
        self.key_field = key_field
        self.items: dict[str, dict] = {}

    def put_item(self, Item: dict):
        self.items[Item[self.key_field]] = Item

    def get_item(self, Key: dict):
        it = self.items.get(Key[self.key_field])
        return {"Item": it} if it else {}

    def scan(self, **_kwargs):
        return {"Items": list(self.items.values())}


class _FakeClient:
    def describe_table(self, TableName: str):
        return {"Table": {"TableStatus": "ACTIVE"}}


class _FakeResource:
    def __init__(self):
        self.tables = {
            "station_layouts": _FakeTable("station_id"),
            "level_events": _FakeTable("station_id"),
            "processing_state": _FakeTable("station_id"),
            "crowdsourced_map": _FakeTable("station_code"),
        }

    def Table(self, name: str):
        return self.tables[name]


def test_generate_crowdsourced_maps_persists_to_crowdsourced_map_table():
    cfg = PipelineConfig.from_env()
    res = _FakeResource()
    store = DynamoCrowdsourcingStore(cfg, client=_FakeClient(), resource=res)

    res.Table("station_layouts").put_item(
        to_dynamodb_safe(
            {
                "station_id": "SBC",
                "version": 1,
                "user_count": 3,
                "nodes": [
                    {
                        "node_id": "pf_2_acc_1",
                        "type": "platform_access",
                        "lat": 12.9781,
                        "lon": 77.5714,
                        "platform_label": "2",
                        "user_count": 3,
                        "confidence": 0.8,
                    },
                    {
                        "node_id": "bridge_1",
                        "type": "bridge",
                        "lat": 12.9783,
                        "lon": 77.5715,
                        "platform_label": "",
                        "user_count": 3,
                        "confidence": 0.85,
                    },
                ],
                "edges": [
                    {"from_node": "pf_2_acc_1", "to_node": "bridge_1", "distance_m": 22, "level_change_m": 7.5}
                ],
                "platforms": {"2": {"access_node_ids": ["pf_2_acc_1"], "boarding_zone_node_ids": []}},
            }
        )
    )

    out = generate_crowdsourced_maps_for_stations(cfg=cfg, store=store)
    assert len(out) == 1
    assert out[0]["station_code"] == "SBC"

    stored = store.get_crowdsourced_map("SBC")
    assert stored is not None
    assert stored["station_code"] == "SBC"
    assert len(stored["blocks"]) == 2
