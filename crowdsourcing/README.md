# Fog Mode Crowdsourced Railway Platform Layout Mapper (`crowdsourcing/`)

Implements **Project Spec v2**: a Python (`boto3`) processing pipeline that reads 1 Hz GPS + barometer traces from AWS DynamoDB (`station_telemetry`), detects level-change events (footover bridges, subways, stairs) and boarding zones, clusters multi-user traces with weighted DBSCAN, and writes navigation graphs into AWS DynamoDB (`station_layouts`, `level_events`, `processing_state`).

## 1. Inspected Input DynamoDB Table (`station_telemetry`, region `ap-south-1`)

Verified via `python -m fogmode_crowdsourcing.inspect_input_table`:
- **Partition key:** `station_date_key` (`S`, format `<STATION_CODE>#YYYY-MM-DD`, e.g. `JTJ#2026-12-19`)
- **Sort key:** `chunk_id` (`S`, format `<epoch_ms>#<session_id>`)
- **TTL:** Enabled on `expires_at` (Unix epoch seconds, `now + 7 days`)
- **Chunk attributes:** `station_code`, `session_id`, `anonymous_user_id`, `train_number`, `platform_scheduled`, `platform_actual` (nullable), `direction` (`departing | arriving | transfer`), `chunk_start`, `chunk_end`, `sample_count`, `uploaded_at`, `samples`
- **Sample attributes (`samples[]`):** `recorded_at` (ISO-8601 UTC), `latitude`, `longitude`, `accuracy_meters`, `speed_mps`, `gps_altitude_m`, `barometer_present`, `pressure_hpa` (units: **hPa**), `baro_altitude_m`

## 2. Output DynamoDB Tables

- **`station_layouts`**: PK `station_id` (`S`) — `version`, `updated_at`, `trace_count`, `user_count`, `nodes` (`entrance | platform_access | bridge | subway | boarding_zone`), `edges`, `platforms`
- **`level_events`**: PK `station_id` (`S`), SK `trace_event_id` (`S`, `<trace_id>#<event_idx>`) — `type` (`up`/`down`), `structure_kind`, `magnitude_m`, `t_start`, `t_end`, GPS + accuracy, `platform_scheduled`, `platform_actual`
- **`processing_state`**: PK `station_id` (`S`) — `last_processed_ts` watermark

## 3. Running Locally & Tests

```zsh
# Inspect live DynamoDB input table
PYTHONPATH=crowdsourcing/src crowdsourcing/.venv/bin/python -m fogmode_crowdsourcing.inspect_input_table

# Run unit & end-to-end synthetic pipeline tests
PYTHONPATH=crowdsourcing/src crowdsourcing/.venv/bin/pytest -v crowdsourcing/tests

# Run batch job for specific stations (or omit --stations to auto-discover)
PYTHONPATH=crowdsourcing/src crowdsourcing/.venv/bin/python -m fogmode_crowdsourcing.runner --stations JTJ SBC
```

## 4. IAM Security Note
- The Flutter app **never** holds AWS keys; it calls the Go REST API (or API Gateway + Lambda `lambda_api_handler`).
- Grant the EventBridge/Lambda pipeline IAM role `dynamodb:Query` + `dynamodb:Scan` (projected keys only) on `station_telemetry`, and `dynamodb:GetItem` / `dynamodb:PutItem` on `station_layouts`, `level_events`, and `processing_state`.
- Grant the read API role `dynamodb:GetItem` on `station_layouts` only.
