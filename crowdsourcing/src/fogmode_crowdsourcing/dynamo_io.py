from __future__ import annotations

import json
import time
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from typing import Any

from botocore.exceptions import ClientError

from .config import PipelineConfig
from .inspect_input_table import decimal_to_native, make_dynamodb_client
from .models import LevelEvent, StationGraph


def to_dynamodb_safe(obj: Any) -> Any:
    """Recursively converts floats into Decimal so boto3 DynamoDB writes succeed."""
    if isinstance(obj, bool):
        return obj
    if isinstance(obj, float):
        return Decimal(str(obj))
    if isinstance(obj, list):
        return [to_dynamodb_safe(x) for x in obj]
    if isinstance(obj, dict):
        return {k: to_dynamodb_safe(v) for k, v in obj.items() if v is not None}
    return obj


class DynamoCrowdsourcingStore:
    """Encapsulates all paginated DynamoDB reads/writes for the crowdsourcing pipeline."""

    def __init__(self, cfg: PipelineConfig, client: Any = None, resource: Any = None):
        self.cfg = cfg
        if client is None or resource is None:
            client, resource = make_dynamodb_client(cfg)
        self.client = client
        self.resource = resource

    def ensure_output_tables(self) -> None:
        self._ensure_table(
            table_name=self.cfg.output_layouts_table,
            key_schema=[{"AttributeName": "station_id", "KeyType": "HASH"}],
            attr_defs=[{"AttributeName": "station_id", "AttributeType": "S"}],
        )
        self._ensure_table(
            table_name=self.cfg.output_events_table,
            key_schema=[
                {"AttributeName": "station_id", "KeyType": "HASH"},
                {"AttributeName": "trace_event_id", "KeyType": "RANGE"},
            ],
            attr_defs=[
                {"AttributeName": "station_id", "AttributeType": "S"},
                {"AttributeName": "trace_event_id", "AttributeType": "S"},
            ],
        )
        self._ensure_table(
            table_name=self.cfg.processing_state_table,
            key_schema=[{"AttributeName": "station_id", "KeyType": "HASH"}],
            attr_defs=[{"AttributeName": "station_id", "AttributeType": "S"}],
        )
        self._ensure_table(
            table_name=self.cfg.crowdsourced_map_table,
            key_schema=[{"AttributeName": "station_code", "KeyType": "HASH"}],
            attr_defs=[{"AttributeName": "station_code", "AttributeType": "S"}],
        )

    def _ensure_table(
        self,
        table_name: str,
        key_schema: list[dict[str, str]],
        attr_defs: list[dict[str, str]],
    ) -> None:
        try:
            self.client.describe_table(TableName=table_name)
            return
        except ClientError as exc:
            if exc.response.get("Error", {}).get("Code") != "ResourceNotFoundException":
                raise
        if not self.cfg.auto_create_tables:
            return

        try:
            self.client.create_table(
                TableName=table_name,
                KeySchema=key_schema,
                AttributeDefinitions=attr_defs,
                BillingMode="PAY_PER_REQUEST",
            )
        except ClientError as exc:
            if exc.response.get("Error", {}).get("Code") != "ResourceInUseException":
                raise

        deadline = time.time() + 45.0
        while time.time() < deadline:
            desc = self.client.describe_table(TableName=table_name)
            if desc.get("Table", {}).get("TableStatus") == "ACTIVE":
                return
            time.sleep(1.0)
        raise TimeoutError(f"Timed out waiting for DynamoDB table {table_name} to become ACTIVE")

    def get_watermark(self, station_id: str) -> float:
        table = self.resource.Table(self.cfg.processing_state_table)
        resp = table.get_item(Key={"station_id": station_id.upper()})
        item = decimal_to_native(resp.get("Item") or {})
        return float(item.get("last_processed_ts") or 0.0)

    def set_watermark(self, station_id: str, last_processed_ts: float) -> None:
        table = self.resource.Table(self.cfg.processing_state_table)
        table.put_item(
            Item=to_dynamodb_safe(
                {
                    "station_id": station_id.upper(),
                    "last_processed_ts": last_processed_ts,
                    "updated_at": datetime.now(timezone.utc).isoformat(),
                }
            )
        )

    def discover_stations(self) -> list[str]:
        """Lists distinct station_code values via key-projected paginated Scan."""
        table = self.resource.Table(self.cfg.input_telemetry_table)
        stations: set[str] = set()
        last_key = None
        while True:
            kwargs: dict[str, Any] = {"ProjectionExpression": "station_code"}
            if last_key:
                kwargs["ExclusiveStartKey"] = last_key
            resp = table.scan(**kwargs)
            for it in resp.get("Items", []):
                code = str(it.get("station_code") or "").strip().upper()
                if code:
                    stations.add(code)
            last_key = resp.get("LastEvaluatedKey")
            if not last_key:
                break
        return sorted(stations)

    def load_telemetry_chunks_since(
        self,
        station_id: str,
        since_ts: float,
    ) -> list[dict[str, Any]]:
        """
        Queries `station_telemetry` per day partition (`<STATION>#YYYY-MM-DD`) from
        the watermark date (max 7 days back due to TTL) through today UTC, with full pagination.
        """
        code = station_id.strip().upper()
        table = self.resource.Table(self.cfg.input_telemetry_table)

        today = datetime.now(timezone.utc).date()
        earliest_allowed = today - timedelta(days=7)
        if since_ts > 0:
            start_date = max(
                earliest_allowed,
                datetime.fromtimestamp(since_ts, tz=timezone.utc).date() - timedelta(days=1),
            )
        else:
            start_date = earliest_allowed

        chunks: list[dict[str, Any]] = []
        day = start_date
        while day <= today:
            pk = f"{code}#{day.isoformat()}"
            last_key = None
            while True:
                kwargs: dict[str, Any] = {
                    "KeyConditionExpression": "station_date_key = :pk",
                    "ExpressionAttributeValues": {":pk": pk},
                }
                if last_key:
                    kwargs["ExclusiveStartKey"] = last_key
                resp = table.query(**kwargs)
                for raw_item in resp.get("Items", []):
                    item = decimal_to_native(raw_item)
                    if since_ts > 0 and _chunk_end_ts(item) <= since_ts:
                        continue
                    chunks.append(item)
                last_key = resp.get("LastEvaluatedKey")
                if not last_key:
                    break
            day += timedelta(days=1)
        return chunks

    def save_level_events(self, events: list[LevelEvent]) -> None:
        if not events:
            return
        table = self.resource.Table(self.cfg.output_events_table)
        for ev in events:
            item = {
                "station_id": ev.station_id,
                "trace_event_id": f"{ev.trace_id}#{ev.event_idx}",
                "trace_id": ev.trace_id,
                "event_idx": ev.event_idx,
                "type": ev.event_type,
                "structure_kind": ev.structure_kind,
                "magnitude_m": ev.magnitude_m,
                "t_start": ev.t_start,
                "t_end": ev.t_end,
                "start_lat": ev.start_lat,
                "start_lon": ev.start_lon,
                "start_accuracy_m": ev.start_accuracy_m,
                "end_lat": ev.end_lat,
                "end_lon": ev.end_lon,
                "end_accuracy_m": ev.end_accuracy_m,
                "anonymous_user_id": ev.anonymous_user_id,
                "platform_scheduled": ev.platform_scheduled,
                "platform_actual": ev.platform_actual,
            }
            table.put_item(Item=to_dynamodb_safe(item))

    def save_station_layout(self, graph: StationGraph) -> None:
        payload = graph.to_dict()
        serialized_size = len(json.dumps(payload).encode("utf-8"))
        if serialized_size >= 390_000:
            raise ValueError(
                f"station_layouts item for {graph.station_id} approaches DynamoDB 400KB limit ({serialized_size} bytes)"
            )
        table = self.resource.Table(self.cfg.output_layouts_table)
        table.put_item(Item=to_dynamodb_safe(payload))

    def get_station_layout(self, station_id: str) -> dict[str, Any] | None:
        table = self.resource.Table(self.cfg.output_layouts_table)
        resp = table.get_item(Key={"station_id": station_id.strip().upper()})
        item = resp.get("Item")
        return decimal_to_native(item) if item else None

    def list_navigation_layout_stations(self) -> list[str]:
        table = self.resource.Table(self.cfg.output_layouts_table)
        codes: list[str] = []
        last_key = None
        while True:
            kwargs: dict[str, Any] = {"ProjectionExpression": "station_id"}
            if last_key:
                kwargs["ExclusiveStartKey"] = last_key
            resp = table.scan(**kwargs)
            for it in resp.get("Items", []):
                sid = str(it.get("station_id") or "").strip().upper()
                if sid:
                    codes.append(sid)
            last_key = resp.get("LastEvaluatedKey")
            if not last_key:
                break
        return sorted(set(codes))

    def save_crowdsourced_map(self, cs_map: dict[str, Any]) -> None:
        serialized_size = len(json.dumps(cs_map).encode("utf-8"))
        if serialized_size >= 390_000:
            raise ValueError(
                f"crowdsourced_map item for {cs_map.get('station_code')} approaches DynamoDB 400KB limit ({serialized_size} bytes)"
            )
        table = self.resource.Table(self.cfg.crowdsourced_map_table)
        table.put_item(Item=to_dynamodb_safe(cs_map))

    def get_crowdsourced_map(self, station_code: str) -> dict[str, Any] | None:
        table = self.resource.Table(self.cfg.crowdsourced_map_table)
        resp = table.get_item(Key={"station_code": station_code.strip().upper()})
        item = resp.get("Item")
        return decimal_to_native(item) if item else None


def _chunk_end_ts(chunk: dict[str, Any]) -> float:
    raw = chunk.get("chunk_end") or chunk.get("uploaded_at")
    if isinstance(raw, (int, float)):
        return float(raw)
    if isinstance(raw, str) and raw:
        try:
            dt = datetime.fromisoformat(raw.replace("Z", "+00:00"))
            return dt.timestamp()
        except ValueError:
            pass
    return 0.0
