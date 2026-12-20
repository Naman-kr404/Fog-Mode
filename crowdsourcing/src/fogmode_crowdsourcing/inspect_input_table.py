from __future__ import annotations

import json
from decimal import Decimal
from typing import Any

import boto3
from botocore.exceptions import ClientError

from .config import PipelineConfig


def decimal_to_native(obj: Any) -> Any:
    """Recursively converts DynamoDB Decimal values into int or float."""
    if isinstance(obj, list):
        return [decimal_to_native(x) for x in obj]
    if isinstance(obj, dict):
        return {k: decimal_to_native(v) for k, v in obj.items()}
    if isinstance(obj, Decimal):
        return int(obj) if obj % 1 == 0 else float(obj)
    return obj


def make_dynamodb_client(cfg: PipelineConfig):
    kwargs: dict[str, Any] = {"region_name": cfg.aws_region}
    if cfg.aws_access_key_id and cfg.aws_secret_access_key:
        kwargs["aws_access_key_id"] = cfg.aws_access_key_id
        kwargs["aws_secret_access_key"] = cfg.aws_secret_access_key
    if cfg.aws_session_token:
        kwargs["aws_session_token"] = cfg.aws_session_token
    if cfg.dynamodb_endpoint:
        kwargs["endpoint_url"] = cfg.dynamodb_endpoint
    return boto3.client("dynamodb", **kwargs), boto3.resource("dynamodb", **kwargs)


def inspect_input_table(cfg: PipelineConfig | None = None, sample_limit: int = 5) -> dict[str, Any]:
    cfg = cfg or PipelineConfig.from_env()
    client, resource = make_dynamodb_client(cfg)

    report: dict[str, Any] = {
        "region": cfg.aws_region,
        "input_table": cfg.input_telemetry_table,
        "all_tables": [],
        "table_exists": False,
        "key_schema": [],
        "attribute_definitions": [],
        "gsis": [],
        "item_count": 0,
        "ttl": {},
        "sample_items": [],
        "inferred_sample_fields": [],
    }

    tables_resp = client.list_tables()
    report["all_tables"] = tables_resp.get("TableNames", [])

    try:
        desc = client.describe_table(TableName=cfg.input_telemetry_table)["Table"]
        report["table_exists"] = True
        report["key_schema"] = desc.get("KeySchema", [])
        report["attribute_definitions"] = desc.get("AttributeDefinitions", [])
        report["gsis"] = [
            {
                "index_name": g.get("IndexName"),
                "key_schema": g.get("KeySchema"),
            }
            for g in desc.get("GlobalSecondaryIndexes", [])
        ]
        report["item_count"] = desc.get("ItemCount", 0)

        ttl_desc = client.describe_time_to_live(TableName=cfg.input_telemetry_table).get(
            "TimeToLiveDescription", {}
        )
        report["ttl"] = ttl_desc

        table = resource.Table(cfg.input_telemetry_table)
        scan_resp = table.scan(Limit=sample_limit)
        samples = [decimal_to_native(it) for it in scan_resp.get("Items", [])]
        report["sample_items"] = samples
        if samples:
            first = samples[0]
            top_keys = sorted(first.keys())
            inner_keys: list[str] = []
            if isinstance(first.get("samples"), list) and first["samples"]:
                inner_keys = sorted(first["samples"][0].keys())
            report["inferred_sample_fields"] = {
                "chunk_keys": top_keys,
                "nested_sample_keys": inner_keys,
            }
    except ClientError as exc:
        if exc.response.get("Error", {}).get("Code") != "ResourceNotFoundException":
            raise
    return report


if __name__ == "__main__":
    print(json.dumps(inspect_input_table(), indent=2, default=str))
