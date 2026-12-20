from __future__ import annotations

from dataclasses import asdict, dataclass, field
from typing import Any


@dataclass
class TelemetryPoint:
    timestamp_s: float
    latitude: float
    longitude: float
    accuracy_m: float | None = None
    speed_mps: float | None = None
    pressure_hpa: float | None = None
    gps_altitude_m: float | None = None


@dataclass
class TraceSession:
    station_id: str
    trace_id: str
    anonymous_user_id: str
    train_number: str = ""
    platform_scheduled: str = ""
    platform_actual: str | None = None
    direction: str = "transfer"  # departing | arriving | transfer
    points: list[TelemetryPoint] = field(default_factory=list)


@dataclass
class ProcessedSample:
    timestamp_s: float
    latitude: float
    longitude: float
    accuracy_m: float
    speed_mps: float
    motion_state: str  # standing | walking | train
    rel_altitude_m: float | None = None


@dataclass
class LevelEvent:
    station_id: str
    trace_id: str
    event_idx: int
    event_type: str  # up | down
    structure_kind: str  # bridge | subway | stairs
    magnitude_m: float
    t_start: float
    t_end: float
    start_lat: float
    start_lon: float
    start_accuracy_m: float
    end_lat: float
    end_lon: float
    end_accuracy_m: float
    anonymous_user_id: str
    platform_scheduled: str = ""
    platform_actual: str | None = None


@dataclass
class AnchorObservation:
    station_id: str
    node_type: str  # entrance | platform_access | bridge | subway | boarding_zone
    lat: float
    lon: float
    accuracy_m: float
    anonymous_user_id: str
    platform_label: str = ""
    level_change_m: float = 0.0
    structure_kind: str = ""


@dataclass
class GraphNode:
    node_id: str
    type: str  # entrance | platform_access | bridge | subway | boarding_zone
    lat: float
    lon: float
    platform_label: str
    user_count: int
    confidence: float

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class GraphEdge:
    from_node: str
    to_node: str
    distance_m: float
    level_change_m: float

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class StationGraph:
    station_id: str
    version: int
    updated_at: str
    nodes: list[GraphNode]
    edges: list[GraphEdge]
    platforms: dict[str, dict[str, list[str]]]
    trace_count: int = 0
    user_count: int = 0

    def to_dict(self) -> dict[str, Any]:
        return {
            "station_id": self.station_id,
            "version": self.version,
            "updated_at": self.updated_at,
            "trace_count": self.trace_count,
            "user_count": self.user_count,
            "nodes": [n.to_dict() for n in self.nodes],
            "edges": [e.to_dict() for e in self.edges],
            "platforms": self.platforms,
        }
