from __future__ import annotations

from statistics import median

from .config import PipelineConfig
from .models import AnchorObservation, LevelEvent, ProcessedSample, TraceSession


def detect_level_events_and_anchors(
    trace: TraceSession,
    samples: list[ProcessedSample],
    cfg: PipelineConfig,
) -> tuple[list[LevelEvent], list[AnchorObservation]]:
    """
    Detects sustained elevation transitions (FOB rise/fall, subway fall/rise, stairs)
    and anchors platform access points + train boarding locations per Spec v2 Steps 3 & 4.
    """
    events: list[LevelEvent] = []
    anchors: list[AnchorObservation] = []

    if len(samples) < 5:
        return events, anchors

    alt_indices = [i for i, s in enumerate(samples) if s.rel_altitude_m is not None]
    if len(alt_indices) < 5:
        # Still check for boarding zone even if barometer is absent.
        boarding = _detect_boarding_anchor(trace, samples)
        if boarding is not None:
            anchors.append(boarding)
        return events, anchors

    raw_transitions: list[dict] = []
    i = 0
    while i < len(samples) - 2:
        start_s = samples[i]
        if start_s.rel_altitude_m is None or start_s.motion_state == "train":
            i += 1
            continue

        # Search forward within [level_window_min_s, level_window_max_s] for strongest sustained climb/descent.
        best_j: int | None = None
        best_delta = 0.0
        for j in range(i + 1, len(samples)):
            end_s = samples[j]
            dt = end_s.timestamp_s - start_s.timestamp_s
            if dt > cfg.level_window_max_s:
                break
            if dt < cfg.level_window_min_s or end_s.rel_altitude_m is None:
                continue
            if end_s.motion_state == "train":
                continue

            delta = end_s.rel_altitude_m - start_s.rel_altitude_m
            if abs(delta) > abs(best_delta):
                best_delta = delta
                best_j = j

        if best_j is None:
            i += 1
            continue

        abs_mag = abs(best_delta)
        if abs_mag < cfg.min_level_change_m or abs_mag > cfg.max_level_change_m:
            i += 1
            continue

        # Must be moving during the transition.
        segment = samples[i : best_j + 1]
        moving_ratio = sum(1 for s in segment if s.motion_state == "walking") / len(segment)
        if moving_ratio < 0.4:
            i += 1
            continue

        # Persistence check: level change must persist for min_persistence_s (rejects door/passing train spikes).
        if not _persists_after(samples, best_j, start_s.rel_altitude_m, best_delta, cfg):
            i += 1
            continue

        end_s = samples[best_j]
        raw_transitions.append(
            {
                "type": "up" if best_delta > 0 else "down",
                "magnitude_m": round(abs_mag, 2),
                "signed_delta_m": best_delta,
                "start": start_s,
                "end": end_s,
                "start_idx": i,
                "end_idx": best_j,
            }
        )
        i = best_j + 1

    # Classify paired patterns: rise+fall = footover bridge; fall+rise = subway; single = stairs.
    idx = 0
    event_counter = 0
    while idx < len(raw_transitions):
        cur = raw_transitions[idx]
        nxt = raw_transitions[idx + 1] if idx + 1 < len(raw_transitions) else None

        if nxt is not None and (nxt["start"].timestamp_s - cur["end"].timestamp_s) <= cfg.bridge_max_gap_s:
            if cur["type"] == "up" and nxt["type"] == "down":
                kind = "bridge"
            elif cur["type"] == "down" and nxt["type"] == "up":
                kind = "subway"
            else:
                kind = "stairs"
        else:
            kind = "stairs"

        if kind in ("bridge", "subway") and nxt is not None:
            for tr in (cur, nxt):
                event_counter += 1
                events.append(
                    _to_level_event(trace, event_counter, tr, kind)
                )
            # Bridge/subway centroid lies midway between top of first transition and start of descent.
            mid_lat = (cur["end"].latitude + nxt["start"].latitude) / 2.0
            mid_lon = (cur["end"].longitude + nxt["start"].longitude) / 2.0
            mid_acc = max(cur["end"].accuracy_m, nxt["start"].accuracy_m)
            anchors.append(
                AnchorObservation(
                    station_id=trace.station_id,
                    node_type=kind,
                    lat=mid_lat,
                    lon=mid_lon,
                    accuracy_m=mid_acc,
                    anonymous_user_id=trace.anonymous_user_id,
                    platform_label="",
                    level_change_m=cur["signed_delta_m"],
                    structure_kind=kind,
                )
            )
            idx += 2
        else:
            event_counter += 1
            events.append(_to_level_event(trace, event_counter, cur, "stairs"))
            idx += 1

    # Anchor entrance + destination platform access per Spec v2 Step 4.
    if events:
        if trace.direction == "arriving":
            first_ev = events[0]
            anchors.append(
                AnchorObservation(
                    station_id=trace.station_id,
                    node_type="platform_access",
                    lat=first_ev.start_lat,
                    lon=first_ev.start_lon,
                    accuracy_m=first_ev.start_accuracy_m,
                    anonymous_user_id=trace.anonymous_user_id,
                    platform_label=trace.platform_scheduled,
                    level_change_m=first_ev.magnitude_m,
                    structure_kind=first_ev.structure_kind,
                )
            )
        else:
            # Departing or transfer: entrance proxy at trace origin before ascent; platform access at final descent.
            origin = samples[0]
            if origin.motion_state != "train":
                anchors.append(
                    AnchorObservation(
                        station_id=trace.station_id,
                        node_type="entrance",
                        lat=origin.latitude,
                        lon=origin.longitude,
                        accuracy_m=origin.accuracy_m,
                        anonymous_user_id=trace.anonymous_user_id,
                    )
                )
            down_events = [e for e in events if e.event_type == "down"]
            final_ev = down_events[-1] if down_events else events[-1]
            anchors.append(
                AnchorObservation(
                    station_id=trace.station_id,
                    node_type="platform_access",
                    lat=final_ev.end_lat,
                    lon=final_ev.end_lon,
                    accuracy_m=final_ev.end_accuracy_m,
                    anonymous_user_id=trace.anonymous_user_id,
                    platform_label=trace.platform_scheduled,
                    level_change_m=-final_ev.magnitude_m
                    if final_ev.event_type == "down"
                    else final_ev.magnitude_m,
                    structure_kind=final_ev.structure_kind,
                )
            )

    boarding = _detect_boarding_anchor(trace, samples)
    if boarding is not None:
        anchors.append(boarding)

    return events, anchors


def _persists_after(
    samples: list[ProcessedSample],
    end_idx: int,
    base_alt: float,
    delta: float,
    cfg: PipelineConfig,
) -> bool:
    end_ts = samples[end_idx].timestamp_s
    hold_vals: list[float] = []
    max_ts = end_ts + cfg.max_persistence_s
    for k in range(end_idx, len(samples)):
        sk = samples[k]
        if sk.timestamp_s > max_ts:
            break
        if sk.rel_altitude_m is not None:
            hold_vals.append(sk.rel_altitude_m)

    # Require actual trace span covering at least min_persistence_s after transition.
    observed_span = samples[min(len(samples) - 1, end_idx)].timestamp_s
    last_in_window = end_ts
    for k in range(end_idx, len(samples)):
        if samples[k].timestamp_s <= max_ts:
            last_in_window = samples[k].timestamp_s
        else:
            break
    if (last_in_window - end_ts) < cfg.min_persistence_s or not hold_vals:
        return False

    med_hold = float(median(hold_vals))
    retained_delta = med_hold - base_alt
    if delta > 0:
        return retained_delta >= 0.65 * delta
    return retained_delta <= 0.65 * delta


def _detect_boarding_anchor(
    trace: TraceSession,
    samples: list[ProcessedSample],
) -> AnchorObservation | None:
    for i, s in enumerate(samples):
        if s.motion_state == "train":
            anchor_sample = samples[i - 1] if i > 0 else s
            return AnchorObservation(
                station_id=trace.station_id,
                node_type="boarding_zone",
                lat=anchor_sample.latitude,
                lon=anchor_sample.longitude,
                accuracy_m=anchor_sample.accuracy_m,
                anonymous_user_id=trace.anonymous_user_id,
                platform_label=trace.platform_scheduled,
            )
    return None


def _to_level_event(
    trace: TraceSession,
    event_idx: int,
    tr: dict,
    kind: str,
) -> LevelEvent:
    start_s: ProcessedSample = tr["start"]
    end_s: ProcessedSample = tr["end"]
    return LevelEvent(
        station_id=trace.station_id,
        trace_id=trace.trace_id,
        event_idx=event_idx,
        event_type=tr["type"],
        structure_kind=kind,
        magnitude_m=tr["magnitude_m"],
        t_start=start_s.timestamp_s,
        t_end=end_s.timestamp_s,
        start_lat=start_s.latitude,
        start_lon=start_s.longitude,
        start_accuracy_m=start_s.accuracy_m,
        end_lat=end_s.latitude,
        end_lon=end_s.longitude,
        end_accuracy_m=end_s.accuracy_m,
        anonymous_user_id=trace.anonymous_user_id,
        platform_scheduled=trace.platform_scheduled,
        platform_actual=trace.platform_actual,
    )
