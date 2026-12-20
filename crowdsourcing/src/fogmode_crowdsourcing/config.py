from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path


def load_dotenv_candidates() -> None:
    """Loads env vars from .env or backend/.env without overriding already-set variables."""
    cwd = Path.cwd()
    repo_root = Path(__file__).resolve().parents[3]
    candidates = [
        cwd / ".env",
        cwd / "backend" / ".env",
        repo_root / "backend" / ".env",
        repo_root / ".env",
    ]
    for path in candidates:
        if not path.is_file():
            continue
        for raw_line in path.read_text(encoding="utf-8").splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            key = k.strip()
            val = v.strip().strip('"').strip("'")
            if key and key not in os.environ:
                os.environ[key] = val
        break


def _get_float(key: str, default: float) -> float:
    raw = os.getenv(key, "").strip()
    if not raw:
        return default
    try:
        return float(raw)
    except ValueError:
        return default


def _get_int(key: str, default: int) -> int:
    raw = os.getenv(key, "").strip()
    if not raw:
        return default
    try:
        return int(raw)
    except ValueError:
        return default


@dataclass(frozen=True)
class PipelineConfig:
    aws_region: str
    aws_access_key_id: str | None
    aws_secret_access_key: str | None
    aws_session_token: str | None
    dynamodb_endpoint: str | None
    auto_create_tables: bool

    # DynamoDB tables
    input_telemetry_table: str
    output_layouts_table: str
    output_events_table: str
    processing_state_table: str
    crowdsourced_map_table: str

    # Preprocessing & signal thresholds (configurable per Spec v2)
    pressure_units: str  # "hpa" | "pa" | "auto"
    local_p0_window_samples: int
    median_filter_window: int
    lowpass_alpha: float
    max_gps_accuracy_m: float

    # Motion & level-change thresholds
    walking_min_speed_mps: float
    train_speed_threshold_mps: float
    train_sustained_seconds: float
    level_window_min_s: float
    level_window_max_s: float
    min_level_change_m: float
    max_level_change_m: float
    min_persistence_s: float
    max_persistence_s: float
    bridge_max_gap_s: float

    # DBSCAN & graph voting thresholds
    dbscan_radius_m: float
    min_independent_users: int
    max_graph_edge_distance_m: float

    @classmethod
    def from_env(cls) -> "PipelineConfig":
        load_dotenv_candidates()
        return cls(
            aws_region=os.getenv("AWS_REGION", "ap-south-1"),
            aws_access_key_id=os.getenv("AWS_ACCESS_KEY_ID") or None,
            aws_secret_access_key=os.getenv("AWS_SECRET_ACCESS_KEY") or None,
            aws_session_token=os.getenv("AWS_SESSION_TOKEN") or None,
            dynamodb_endpoint=os.getenv("DYNAMODB_ENDPOINT") or None,
            auto_create_tables=os.getenv("DYNAMODB_AUTO_CREATE_TABLE", "true").lower()
            in ("1", "true", "yes"),
            input_telemetry_table=os.getenv("DYNAMODB_TELEMETRY_TABLE", "station_telemetry"),
            output_layouts_table=os.getenv("DYNAMODB_NAV_LAYOUTS_TABLE", "station_layouts"),
            output_events_table=os.getenv("DYNAMODB_LEVEL_EVENTS_TABLE", "level_events"),
            processing_state_table=os.getenv(
                "DYNAMODB_PROCESSING_STATE_TABLE", "processing_state"
            ),
            crowdsourced_map_table=os.getenv(
                "DYNAMODB_CROWDSOURCED_MAP_TABLE", "crowdsourced_map"
            ),
            pressure_units=os.getenv("PRESSURE_UNITS", "hpa").lower(),
            local_p0_window_samples=_get_int("LOCAL_P0_WINDOW_SAMPLES", 30),
            median_filter_window=_get_int("MEDIAN_FILTER_WINDOW", 5),
            lowpass_alpha=_get_float("LOWPASS_ALPHA", 0.35),
            max_gps_accuracy_m=_get_float("MAX_GPS_ACCURACY_M", 35.0),
            walking_min_speed_mps=_get_float("WALKING_MIN_SPEED_MPS", 0.35),
            train_speed_threshold_mps=_get_float("TRAIN_SPEED_THRESHOLD_MPS", 5.0),
            train_sustained_seconds=_get_float("TRAIN_SUSTAINED_SECONDS", 10.0),
            level_window_min_s=_get_float("LEVEL_WINDOW_MIN_S", 5.0),
            level_window_max_s=_get_float("LEVEL_WINDOW_MAX_S", 30.0),
            min_level_change_m=_get_float("MIN_LEVEL_CHANGE_M", 4.0),
            max_level_change_m=_get_float("MAX_LEVEL_CHANGE_M", 12.0),
            min_persistence_s=_get_float("MIN_PERSISTENCE_S", 10.0),
            max_persistence_s=_get_float("MAX_PERSISTENCE_S", 20.0),
            bridge_max_gap_s=_get_float("BRIDGE_MAX_GAP_S", 90.0),
            dbscan_radius_m=_get_float("DBSCAN_RADIUS_M", 20.0),
            min_independent_users=_get_int("MIN_INDEPENDENT_USERS", 3),
            max_graph_edge_distance_m=_get_float("MAX_GRAPH_EDGE_DISTANCE_M", 250.0),
        )
