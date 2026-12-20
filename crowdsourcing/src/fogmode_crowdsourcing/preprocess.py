from __future__ import annotations

import math
from datetime import datetime, timezone
from statistics import median
from typing import Any

from .config import PipelineConfig
from .models import ProcessedSample, TelemetryPoint, TraceSession


def parse_timestamp_s(raw: Any) -> float | None:
    if raw is None:
        return None
    if isinstance(raw, (int, float)):
        val = float(raw)
        return val / 1000.0 if val > 1e12 else val
    if isinstance(raw, str):
        s = raw.strip()
        if not s:
            return None
        try:
            dt = datetime.fromisoformat(s.replace("Z", "+00:00"))
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
            return dt.timestamp()
        except ValueError:
            return None
    return None


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    earth_r = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2.0) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2.0) ** 2
    return 2.0 * earth_r * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def pressure_to_rel_altitude_m(pressure_hpa: float, p0_hpa: float) -> float:
    if pressure_hpa <= 0 or p0_hpa <= 0:
        return 0.0
    return 44330.0 * (1.0 - math.pow(pressure_hpa / p0_hpa, 1.0 / 5.255))


def normalize_pressure_hpa(raw_pressure: float | None, mode: str) -> float | None:
    if raw_pressure is None or raw_pressure <= 0:
        return None
    if mode == "pa" or (mode == "auto" and raw_pressure > 2000.0):
        return raw_pressure / 100.0
    return raw_pressure


def group_chunks_into_traces(chunks: list[dict[str, Any]]) -> list[TraceSession]:
    """Groups DynamoDB telemetry chunks by (station_code, session_id) and sorts samples chronologically."""
    by_trace: dict[tuple[str, str], TraceSession] = {}

    for chunk in chunks:
        station = str(chunk.get("station_code") or "").strip().upper()
        if not station:
            continue
        session_id = str(chunk.get("session_id") or chunk.get("chunk_id") or "").strip()
        if not session_id:
            continue
        anon_id = str(chunk.get("anonymous_user_id") or session_id).strip()

        key = (station, session_id)
        trace = by_trace.get(key)
        if trace is None:
            trace = TraceSession(
                station_id=station,
                trace_id=session_id,
                anonymous_user_id=anon_id,
                train_number=str(chunk.get("train_number") or "").strip(),
                platform_scheduled=str(chunk.get("platform_scheduled") or "").strip(),
                platform_actual=chunk.get("platform_actual"),
                direction=str(chunk.get("direction") or "transfer").strip().lower(),
            )
            by_trace[key] = trace
        else:
            if not trace.platform_scheduled and chunk.get("platform_scheduled"):
                trace.platform_scheduled = str(chunk["platform_scheduled"]).strip()
            if not trace.train_number and chunk.get("train_number"):
                trace.train_number = str(chunk["train_number"]).strip()

        for s in chunk.get("samples") or []:
            ts = parse_timestamp_s(s.get("recorded_at"))
            lat = s.get("latitude")
            lon = s.get("longitude")
            if ts is None or lat is None or lon is None:
                continue
            trace.points.append(
                TelemetryPoint(
                    timestamp_s=ts,
                    latitude=float(lat),
                    longitude=float(lon),
                    accuracy_m=float(s["accuracy_meters"])
                    if s.get("accuracy_meters") is not None
                    else None,
                    speed_mps=float(s["speed_mps"])
                    if s.get("speed_mps") is not None
                    else None,
                    pressure_hpa=float(s["pressure_hpa"])
                    if s.get("pressure_hpa") is not None
                    else None,
                    gps_altitude_m=float(s["gps_altitude_m"])
                    if s.get("gps_altitude_m") is not None
                    else None,
                )
            )

    traces: list[TraceSession] = []
    for trace in by_trace.values():
        trace.points.sort(key=lambda p: p.timestamp_s)
        traces.append(trace)
    return traces


def preprocess_trace(trace: TraceSession, cfg: PipelineConfig) -> list[ProcessedSample]:
    """Filters poor GPS points, smooths barometric relative altitude, and labels motion state."""
    filtered: list[TelemetryPoint] = []
    for pt in trace.points:
        acc = pt.accuracy_m if pt.accuracy_m is not None else 15.0
        if acc > cfg.max_gps_accuracy_m:
            continue
        filtered.append(pt)

    if not filtered:
        return []

    # Compute local reference p0 over initial short window (prevents weather drift).
    pressures = [
        normalize_pressure_hpa(p.pressure_hpa, cfg.pressure_units) for p in filtered
    ]
    valid_pressures = [p for p in pressures if p is not None]
    raw_rel_alts: list[float | None] = [None] * len(filtered)

    if valid_pressures:
        init_window = valid_pressures[: max(1, min(cfg.local_p0_window_samples, len(valid_pressures)))]
        p0 = float(median(init_window))
        for idx, p_hpa in enumerate(pressures):
            if p_hpa is not None:
                raw_rel_alts[idx] = pressure_to_rel_altitude_m(p_hpa, p0)

    # Apply median filter followed by exponential low-pass filter to remove ±0.1 hPa noise.
    half = max(0, cfg.median_filter_window // 2)
    smoothed_alts: list[float | None] = [None] * len(filtered)
    last_lp: float | None = None
    alpha = max(0.05, min(1.0, cfg.lowpass_alpha))

    for i in range(len(filtered)):
        if raw_rel_alts[i] is None:
            continue
        lo = max(0, i - half)
        hi = min(len(filtered), i + half + 1)
        win = [raw_rel_alts[j] for j in range(lo, hi) if raw_rel_alts[j] is not None]
        if not win:
            continue
        med_val = float(median(win))
        if last_lp is None:
            last_lp = med_val
        else:
            last_lp = alpha * med_val + (1.0 - alpha) * last_lp
        smoothed_alts[i] = last_lp

    # Estimate speeds from GPS speed field or consecutive coordinates.
    speeds: list[float] = [0.0] * len(filtered)
    for i, pt in enumerate(filtered):
        if pt.speed_mps is not None and pt.speed_mps >= 0:
            speeds[i] = pt.speed_mps
        elif i > 0:
            dt = pt.timestamp_s - filtered[i - 1].timestamp_s
            if dt > 0.2:
                dist = haversine_m(
                    filtered[i - 1].latitude,
                    filtered[i - 1].longitude,
                    pt.latitude,
                    pt.longitude,
                )
                speeds[i] = dist / dt

    # Label motion states (train requires sustained speed >= threshold).
    motion_states: list[str] = []
    train_streak_start: float | None = None
    for i, spd in enumerate(speeds):
        ts = filtered[i].timestamp_s
        if spd >= cfg.train_speed_threshold_mps:
            if train_streak_start is None:
                train_streak_start = ts
            if (ts - train_streak_start) >= cfg.train_sustained_seconds:
                motion_states.append("train")
            else:
                motion_states.append("walking")
        else:
            train_streak_start = None
            motion_states.append("walking" if spd >= cfg.walking_min_speed_mps else "standing")

    # Backfill initial samples of a sustained train sequence once sustained threshold hits.
    for i in range(len(motion_states)):
        if motion_states[i] == "train":
            j = i - 1
            while j >= 0 and speeds[j] >= cfg.train_speed_threshold_mps and motion_states[j] != "train":
                motion_states[j] = "train"
                j -= 1

    out: list[ProcessedSample] = []
    for i, pt in enumerate(filtered):
        out.append(
            ProcessedSample(
                timestamp_s=pt.timestamp_s,
                latitude=pt.latitude,
                longitude=pt.longitude,
                accuracy_m=pt.accuracy_m if pt.accuracy_m is not None else 15.0,
                speed_mps=speeds[i],
                motion_state=motion_states[i],
                rel_altitude_m=smoothed_alts[i],
            )
        )
    return out
