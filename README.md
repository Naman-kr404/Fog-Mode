# Fog Mode — Intelligent Connecting Train Risk Alert & Crowdsourced Station Navigation System

**Fog Mode** is a smart railway journey assistant built to stop passengers from missing connecting trains.

Most railway tracking apps show individual train schedules and delays in isolation—for example, telling you your first train is **18 minutes late**. That still leaves the hardest, most stressful question unanswered:

> **"Will I actually catch my connecting train at the interchange station—and if I do make it there in time, where is the footover bridge so I don't get lost looking for my next platform?"**

Fog Mode answers both questions by combining **probabilistic connection-risk prediction** with **crowdsourced station platform & footover-bridge navigation**, powered by a **Flutter mobile app**, a **Go backend**, a **Python sensor-clustering pipeline**, and **AWS DynamoDB**.

---

## Table of Contents

1. [Download & Try the App (Android APK)](#download--try-the-app-android-apk)
2. [App Screenshots](#app-screenshots)
3. [The Problem Fog Mode Solves](#the-problem-fog-mode-solves)
3. [How Fog Mode Works — Feature by Feature](#how-fog-mode-works--feature-by-feature)
   - [1. Automatic Two-Train Trip Lookup (NTES)](#1-automatic-two-train-trip-lookup-ntes)
   - [2. Real Connection Margin & Walking Profile](#2-real-connection-margin--walking-profile)
   - [3. Uncertainty Scoring & Calm Alert Hysteresis](#3-uncertainty-scoring--calm-alert-hysteresis)
   - [4. Live Alternative Later Trains](#4-live-alternative-later-trains)
   - [5. Visual Station Platform Maps & Feedback Voting](#5-visual-station-platform-maps--feedback-voting)
   - [6. Mobile GPS + Barometer Footover Bridge Detector](#6-mobile-gps--barometer-footover-bridge-detector)
   - [7. Battery-Safe Crowdsourced Sensor Collection (1 Hz -> 60s Batches)](#7-battery-safe-crowdsourced-sensor-collection-1-hz---60s-batches)
   - [8. Turning Raw Phone Sensors into Station & Footbridge Maps (Python Pipeline)](#8-turning-raw-phone-sensors-into-station--footbridge-maps-python-pipeline)
   - [9. Green vs. Red Combined Verification & Step-by-Step Mobile Route](#9-green-vs-red-combined-verification--step-by-step-mobile-route)
4. [System Architecture & Tech Stack](#system-architecture--tech-stack)
5. [Project Folder Structure](#project-folder-structure)
6. [AWS DynamoDB Tables & Serverless Design](#aws-dynamodb-tables--serverless-design)
7. [API Endpoints Reference](#api-endpoints-reference)
8. [Running Locally & Running Tests](#running-locally--running-tests)

---

## Download & Try the App (Android APK)

- **Direct APK Download:** [**Download `fog-mode.apk`**](https://github.com/Naman-kr404/Fog-Mode/raw/main/releases/fog-mode.apk) *(or open [releases/fog-mode.apk](releases/fog-mode.apk))*
- **Zero local setup needed:** This release APK is pre-configured to talk to the live backend hosted on **AWS EC2 (`http://16.4.33.207:8080`)**.
- **How to install on Android:** Download `fog-mode.apk` on your Android phone, tap to open it, allow **Install unknown apps** if prompted, and grant location/motion permissions inside the app if you want to test sensor features.
- **Switching backend URL:** You can point the app to any local or custom backend anytime via the **Settings (gear) icon** in the top bar.
- **iOS users:** Open `mobile/ios/Runner.xcworkspace` in Xcode on macOS, sign with your Apple ID, and run `flutter run --release` from `mobile/` (`Info.plist` already includes GPS, barometer, and EC2 network permissions).

---

## App Screenshots

These screens are rendered directly from the Flutter app ([mobile/](mobile/)) using a **Bengaluru (SBC) -> Jolarpettai Junction (JTJ) -> Chennai (MAS)** connection:

<table>
  <tr>
    <td align="center" valign="top">
      <strong>1. Connection Risk &amp; Later Trains</strong><br/>
      <img src="docs/screenshots/mobile_home_risk.png" width="230" alt="Fog Mode Connection Risk and Later Trains"/><br/>
      <sub>Shows <code>High Risk</code>, real transfer <code>Margin (-1.0 min)</code>, platform walk time, and earliest catchable NTES backup trains.</sub>
    </td>
    <td align="center" valign="top">
      <strong>2. Green / Red Verified Platform Map</strong><br/>
      <img src="docs/screenshots/mobile_combined_map.png" width="230" alt="Green and Red Verified Station Platform Map"/><br/>
      <sub>Overlays user layouts with crowdsourced GPS/barometer tracks (green = verified, red = unverified) plus <code>Yes / No</code> accuracy voting.</sub>
    </td>
    <td align="center" valign="top">
      <strong>3. GPS, Barometer &amp; Geofence</strong><br/>
      <img src="docs/screenshots/mobile_sensors_fob.png" width="230" alt="GPS, Barometer, Footover Bridge Detector and 1Hz Geofence Collector"/><br/>
      <sub>Detects <code>+10 m</code> footover-bridge climbs in 3 min and uploads 60s gzipped 1 Hz batches inside a <code>1.5 km</code> station geofence.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="top">
      <strong>4. Step-by-Step Platform Route</strong><br/>
      <img src="docs/screenshots/mobile_platform_route.png" width="230" alt="Crowdsourced Step-by-Step Platform Route Guide"/><br/>
      <sub>Guides passengers from their arrival coach over the central footover bridge straight to their connecting train platform.</sub>
    </td>
    <td align="center" valign="top">
      <strong>5. Drag-and-Drop Map Builder</strong><br/>
      <img src="docs/screenshots/mobile_map_editor.png" width="230" alt="Interactive Create Platform Map Editor"/><br/>
      <sub>Lets travellers visually draw, resize, and save platforms, footbridges, underpasses, and entrances into DynamoDB.</sub>
    </td>
    <td></td>
  </tr>
</table>

---

## The Problem Fog Mode Solves

Imagine you are travelling from **Bengaluru (SBC) -> Chennai (MAS)** using two connecting trains through **Jolarpettai Junction (JTJ)**:
- **Train 1 (`#12608` Lalbagh Express):** Scheduled arrival at JTJ at `10:30 AM` on **Platform 2**.
- **Train 2 (`#12610` Chennai Express):** Scheduled departure from JTJ at `11:00 AM` on **Platform 5**.

On paper you have a **30-minute window**. But in the real world:
1. Train 1 gets **18 minutes late** (`10:48 AM` arrival) — leaving only **12 minutes** before Train 2 departs.
2. Walking from **Platform 2 to Platform 5** up and down a footover bridge takes **~8 minutes** (even longer with heavy luggage or stairs/lifts), plus you need a **safety buffer**.
3. Live train updates sometimes **freeze or lag** for 15–30 minutes—making delays look smaller than they actually are.
4. Once you step onto a crowded, unfamiliar platform, **asking strangers for the footover bridge or platform direction wastes 4–7 critical minutes** and often leads to wrong turns.
5. Even if you miss Train 2, basic delay indicators don't tell you **what later trains can still get you to Chennai**.

Fog Mode solves every single one of these problems in one mobile assistant.

---

## How Fog Mode Works — Feature by Feature

### 1. Automatic Two-Train Trip Lookup (NTES)
Instead of typing arrival times, station codes, and durations manually:
- Tap **`+ New trip`** and enter only the **train number and journey date** for Train 1 and Train 2.
- The Go backend (`internal/ntes/`) fetches both trains' routes, scheduled timings, platform info, and live delay status from **NTES**, automatically detects the common **interchange junction** (e.g., `JTJ`), and creates a monitored journey.

### 2. Real Connection Margin & Walking Profile
Fog Mode computes your actual remaining breathing room—called **Margin ($M$)**:

$$M = D - A - T - B$$

- **$D$**: Connecting train's scheduled departure time
- **$A$**: First train's expected arrival time (adjusted if telemetry is stale and delay is accelerating)
- **$T$**: Estimated platform-to-platform walking time at the interchange station
- **$B$**: Your personal safety buffer (default `5 min`, configurable)

**How transfer time ($T$) adapts to you (`internal/risk/transfer.go`):**
- Uses station-specific distances (`footbridge`, `underpass`, `same_platform`) or conservative station-size estimates when a platform is still `TBD` (`7 min` for small stations, `9 min` for 4–7 platforms, `11 min` for 8+ platforms).
- Scales by your **walking profile**:
  - `Fast`: `0.80×`
  - `Normal`: `1.00×`
  - `With luggage`: `1.30×` *(or `+2 min` extra if toggled separately)*
  - `Step-free / assisted`: `1.60×` *(or `+3 min` extra for lifts/ramps)*

### 3. Uncertainty Scoring & Calm Alert Hysteresis
Real train arrival estimates are uncertain. Fog Mode models arrival jitter as a normal distribution ($\sigma$) starting at a `3.0 min` base and **widening automatically** when:
- Live telemetry is missing (`+6.0 min`) or stale (`> 5 min` old, up to `+12.0 min`)
- The train has a long remaining journey (`up to +7.0 min`)
- Delays have been rising rapidly (`> 5 min/hr`, up to `+5.0 min`)
- Platform assignments are not yet announced (`+2.5 min`)

From $M$ and $\sigma$, Fog Mode computes your exact **Miss Probability**:

$$P(\text{miss}) = \frac{1}{2}\operatorname{erfc}\!\left(\frac{M}{\sigma\sqrt{2}}\right)$$

and classifies connections into **Low (`< 25%`)**, **Medium (`>= 25%`)**, **High (`>= 50%`)**, and **Critical (`>= 75%` or `M <= -4.0 min`)**.

**Alert Hysteresis (`internal/risk/hysteresis.go`) prevents alert spam:**
- **No early panic:** Suppresses early `Medium` warnings when departure is still `> 2 hours` away unless miss risk exceeds `35%`.
- **No flickering notifications:** Once an alert triggers, miss probability must improve by at least **10 percentage points** below the tier boundary (after a `2-minute` stabilization cooldown) before downgrading.
- Live risk snapshots and alerts stream straight to the phone over **Server-Sent Events (SSE)**.

### 4. Live Alternative Later Trains
If your margin drops below safe levels, tapping **`Look up later trains`** queries NTES live trains departing from the interchange station toward your final destination, ordered **earliest after Train 1 actually arrives**, and badges each option **`Catchable`** or **`Tight transfer`** based on your walking transfer time.

### 5. Visual Station Platform Maps & Feedback Voting
- Passengers can view a clear visual diagram of platforms, footbridges, underpasses, and entrances for any station—highlighting where **Train 1 arrives** and **Train 2 departs** with a dashed path across the footbridge.
- If no map exists for a station, tap **`Create platform map`** to drag, resize, and label rectangular platform/footbridge/entrance boxes on a grid and save directly to AWS DynamoDB (`station_map`).
- Beneath every displayed map, **`Is the platform map shown correct?`** lets travellers vote **`Yes`** or **`No`** (with an optional comment), tracking community accuracy (`confirmed_count` / `incorrect_count`).

### 6. Mobile GPS + Barometer Footover Bridge Detector
Inside the Flutter app's **Location & altitude sensors** card (`mobile/lib/services/footover_bridge_monitor.dart`):
- Requests explicit user opt-in for **GPS** (`ACCESS_FINE_LOCATION`) and **Barometer** (`SENSOR_TYPE_PRESSURE` on Android / `CMAltimeter` on iOS).
- Includes a **3-minute Footover Bridge timer** that converts barometric pressure changes into relative altitude (falling back to GPS altitude if the phone lacks a barometer).
- As soon as your climb reaches **`+10.0 m`** within the 3-minute window, it alerts: **"You are on the footover-bridge"**.

### 7. Battery-Safe Crowdsourced Sensor Collection (1 Hz -> 60s Batches)
Sending an HTTP request every second drains phone batteries and floods servers. Instead, `StationTelemetryCollector` (`mobile/lib/services/station_telemetry_collector.dart`):
1. Watches your distance to nearby railway stations every `30 s` using Haversine distance.
2. Starts **1 Hz** (`1 sample/sec`) local buffering **only when you are inside a `1.5 km` station geofence**.
3. Uploads **1 gzip-compressed JSON batch every `60 samples` (60 seconds)**—and immediately flushes buffered data when leaving the geofence or stopping tracking (keeping up to `7200` samples = 2 hours buffered safely if offline).
4. The Go backend writes each chunk directly to AWS DynamoDB (`station_telemetry`) with an automatic **7-day Time-to-Live (`TTL`)** so raw traces expire automatically.

### 8. Turning Raw Phone Sensors into Station & Footbridge Maps (Python Pipeline)
Phone GPS alone has `5–20 m` of drift—too noisy to tell parallel platforms apart. The Python pipeline (`crowdsourcing/src/fogmode_crowdsourcing/`) solves this cleanly:
1. **Preprocess (`preprocess.py`):** Converts raw barometric pressure (`hPa`) into relative altitude using a local baseline (`p0` median window) so weather drift never skews readings, applies median + low-pass smoothing, and drops low-accuracy GPS points (`> 35 m` error).
2. **Extract Level Events (`level_events.py`):** Detects `5–30 s` climbs/descents between `4–12 m` that **persist for `10–20 s`** (rejecting brief pressure spikes from passing trains/doors). Recognizes **Rise -> Flat Walk -> Fall** as a **footover bridge**, **Fall -> Rise** as a **subway**, and **walking -> >5 m/s sustained speed** as the **boarding zone**.
3. **Cluster & Build Graph (`clustering.py`, `graph_builder.py`):** Runs **DBSCAN** (`20 m` radius) across independent users. Only structures confirmed by **`>= 3` independent users** enter `station_layouts`, while `processing_state` stores a per-station watermark so batch runs never reprocess old data.
4. **Generate Canvas Map (`crowdsourced_map_builder.py`):** Projects each clustered platform centroid `(lat, lon)` into a fixed-size platform block (`340 × 42`) and links joined platforms with multi-waypoint footover bridge coordinates inside the **`crowdsourced_map`** DynamoDB table.

### 9. Green vs. Red Combined Verification & Step-by-Step Mobile Route
- **Combined Verified Map (`backend/internal/domain/combine_maps.go`):** When fetching `/api/v1/stations/:code/combined-map`, the backend merges the manual user-created layout (`station_map`) with the sensor-built layout (`crowdsourced_map`):
  - **Green (`verified`):** Manual platform/footbridge placement matches crowdsourced GPS + barometer data.
  - **Red (`unverified`):** No crowdsourced data exists yet, or sensor paths suggest a shifted location—giving travellers a one-tap option to update placement (`SuggestedPlacement`).
- **Turn-by-Turn Mobile Platform Route (`mobile/lib/crowdsourcing/platform_route_screen.dart`):** Auto-detects the nearest railway station using GPS, loads the crowdsourced graph, and shows exact step-by-step instructions (e.g., *Platform 1 -> Climb central Footover Bridge -> Descend to Platform 5*) alongside exact bridge coordinates so you can exit near the closest coach and cut minutes off your transfer.

---

## System Architecture & Tech Stack

```text
+-------------------------------------------------------------------+
| Flutter Mobile App (mobile/) — Android APK & iOS                  |
|  • Trip risk monitor, NTES delay refresh & later train lookup     |
|  • Drag-and-drop Platform Map Builder + Green/Red Combined Viewer |
|  • Native GPS & Barometer (3-min +10m FOB detector)               |
|  • 1.5 km Geofenced 1 Hz collector -> gzipped 60s batches         |
|  • Step-by-step Crowdsourced Platform Route guide                 |
+---------------------------------+---------------------------------+
                                  | REST + Server-Sent Events (SSE)
                                  v
+-------------------------------------------------------------------+
| Go + Gin Backend (backend/) — Deployed on AWS EC2 (ap-south-1)    |
|  • cmd/server    HTTP server, graceful shutdown, zap logging      |
|  • ntes/         Live NTES train schedule, delay & alt lookup     |
|  • risk/         Transfer walk scorer, Margin/Sigma/P(miss),      |
|                  and Alert Hysteresis                             |
|  • domain/       Green/Red CombineStationMaps verification logic  |
|  • repository/   AWS DynamoDB (aws-sdk-go-v2), Postgres, Memory   |
+---------------------------------+---------------------------------+
                                  |
                                  v
+-------------------------------------------------------------------+
| AWS Cloud & Python Pipeline                                       |
|  • Amazon DynamoDB: station_map, station_telemetry (7-day TTL),   |
|    level_events, processing_state, station_layouts,               |
|    crowdsourced_map                                               |
|  • crowdsourcing/: Python + boto3 pipeline (altitude filtering,   |
|    level-event extraction, DBSCAN clustering, map builder)        |
|  • lambda_handler.py: AWS Lambda + EventBridge + API Gateway      |
+-------------------------------------------------------------------+
```

**Core Technologies:**
- **Mobile:** Flutter, Dart, Android Kotlin (`MainActivity.kt`), iOS Swift (`AppDelegate.swift`), `http`
- **Backend:** Go (`1.25`), Gin, `goquery`, `aws-sdk-go-v2`, `pgx/v5`, `go-redis`, `zap`
- **Data / ML Pipeline:** Python (`3.14`), `boto3`, DBSCAN spatial clustering, barometric hypsometric altitude math
- **Cloud & Infra:** AWS DynamoDB (with TTL), AWS EC2 (`systemd` service), Docker & Docker Compose, PostgreSQL, Redis

---

## Project Folder Structure

```text
.
├── backend/
│   ├── cmd/server/main.go                 # Backend entrypoint & graceful shutdown
│   ├── internal/
│   │   ├── api/                           # Gin router, REST handlers, telemetry & SSE endpoints
│   │   ├── config/                        # Env loader (.env / environment variables)
│   │   ├── domain/                        # Core models, interfaces & Green/Red CombineStationMaps
│   │   ├── ntes/                          # Live NTES HTTP client & HTML schedule/status parser
│   │   ├── risk/                          # Transfer walk calculator, Risk Engine & Alert Hysteresis
│   │   ├── service/                       # Journey orchestration, NTES lookup & SSE NotificationService
│   │   ├── cache/                         # In-memory & Redis status caches
│   │   └── repository/
│   │       ├── dynamodb/                  # DynamoDB stores (maps, telemetry w/ TTL, layouts, nav)
│   │       ├── postgres/                  # PostgreSQL journey/risk store
│   │       └── memory/                    # Pre-seeded in-memory fallback store
│   ├── migrations/001_initial_schema.sql  # PostgreSQL schema
│   ├── Dockerfile                         # Multi-stage Linux container build
│   └── .env.example                       # Sample environment variables
├── mobile/
│   ├── lib/
│   │   ├── main.dart                      # App theme & entry widget
│   │   ├── models/fogmode_models.dart     # Trip, risk, layout & telemetry models
│   │   ├── screens/                       # HomeScreen, NewTripScreen, PlatformMapEditorScreen
│   │   ├── widgets/                       # ConnectionOverviewCard, LocationSensorsCard,
│   │   │                                  # StationPlatformMapCard, AlertHistoryCard, StatusCard
│   │   ├── services/                      # FogModeApiClient, SensorService, FootoverBridgeMonitor,
│   │   │                                  # StationTelemetryCollector
│   │   └── crowdsourcing/                 # Crowdsourced route models, API client & PlatformRouteScreen
│   ├── android/                           # Kotlin MethodChannel GPS + Barometer implementation
│   ├── ios/                               # Swift MethodChannel + Info.plist permissions & ATS
│   └── test/                              # 16 unit & widget tests
├── crowdsourcing/
│   ├── src/fogmode_crowdsourcing/         # Python pipeline (preprocess, level_events, clustering,
│   │                                      # graph_builder, crowdsourced_map_builder, lambda_handler)
│   ├── tests/                             # 7 synthetic end-to-end & map builder tests
│   └── README.md                          # Pipeline & IAM security guide
├── releases/
│   └── fog-mode.apk                       # Ready-to-download release Android APK (points to EC2)
└── docker-compose.yml                     # Local Postgres + Redis + Go backend stack
```

---

## AWS DynamoDB Tables & Serverless Design

Fog Mode uses **Amazon DynamoDB** (`ap-south-1`, on-demand capacity) across six tables:

| Table Name | Purpose | Keys / Lifecycle |
| --- | --- | --- |
| **`station_map`** | Traveller-drawn platform/footbridge maps + `Yes/No` accuracy vote counts | PK: `station_code` (`S`) |
| **`station_telemetry`** | 60-second batched 1 Hz GPS + barometer chunks from phones inside 1.5 km geofences | PK: `station_date_key` (`<CODE>#YYYY-MM-DD`), SK: `chunk_id` (`<epoch_ms>#<session>`); **7-day TTL (`expires_at`)** |
| **`level_events`** | Extracted climb/descent events (footover bridges, subways, stairs) | PK: `station_id` (`S`), SK: `trace_event_id` (`S`) |
| **`processing_state`** | Incremental watermark so scheduled pipeline runs skip already-processed traces | PK: `station_id` (`S`) |
| **`station_layouts`** | DBSCAN-clustered navigation graph (`nodes`, `edges`, `platforms`, confidence) | PK: `station_id` (`S`) |
| **`crowdsourced_map`** | GPS-anchored visual rectangles + multi-point FOB coordinates merged with `station_map` | PK: `station_code` (`S`) |

> **Security Principle:** Mobile clients **never** embed AWS credentials. Phones talk only to the Go backend (or API Gateway + Lambda `lambda_api_handler`), while backend/pipeline roles follow least-privilege IAM scoping.

---

## API Endpoints Reference

| Method | Path | Description |
| --- | --- | --- |
| `GET` | `/health` | Backend health & active storage backends (DynamoDB / Postgres / Memory) |
| `GET` | `/api/v1/stations` | List station metadata & coordinates (used for geofencing & nearest-station lookup) |
| `POST` | `/api/v1/ntes/connection-lookup` | Fetch Train 1 + Train 2 routes from NTES and detect common interchange stations |
| `GET` | `/api/v1/ntes/train` | Look up single-train live schedule & running status on NTES |
| `GET` | `/api/v1/journeys` | List monitored journeys |
| `POST` | `/api/v1/journeys` | Create a new connecting journey |
| `GET` | `/api/v1/journeys/:id` | Get full `JourneySnapshot` (legs, latest status, risk, alert history) |
| `DELETE` | `/api/v1/journeys/:id` | Delete a journey |
| `POST` | `/api/v1/journeys/:id/status` | Submit manual delay, delay trend, platform, or staleness update |
| `POST` | `/api/v1/journeys/:id/refresh` | Refresh live NTES delay & expected arrival for Train 1 |
| `GET` | `/api/v1/journeys/:id/alternatives` | Search live NTES later connecting trains ordered earliest after arrival |
| `PUT` | `/api/v1/journeys/:id/preferences` | Update walking speed, heavy luggage, lift access & safety buffer |
| `GET` | `/api/v1/journeys/:id/events` | Subscribe to live SSE updates (`snapshot`, `alert`, `heartbeat`) |
| `GET` | `/api/v1/station-layouts` | List all saved station platform maps |
| `GET` | `/api/v1/stations/:code/layout` | Get user-created `station_map` for a station |
| `PUT` | `/api/v1/stations/:code/layout` | Save/update a user-created platform map in DynamoDB |
| `POST` | `/api/v1/stations/:code/layout/feedback` | Submit `Yes / No` map accuracy feedback + optional note |
| `GET` | `/api/v1/stations/:code/combined-map` | Get merged `station_map` + `crowdsourced_map` with green/red verification flags |
| `GET` | `/api/v1/crowdsourced-maps` | List all generated crowdsourced coordinate maps |
| `GET` | `/api/v1/stations/:code/crowdsourced-map` | Get a single station's `crowdsourced_map` |
| `POST` | `/api/v1/telemetry/batch` | Ingest gzipped/JSON 1 Hz telemetry batches into `station_telemetry` (7-day TTL) |
| `GET` | `/api/v1/stations/:code/telemetry` | Inspect recent telemetry chunks for a station |
| `GET` | `/api/v1/stations/:code/navigation` | Get step-by-step crowdsourced navigation route for a target platform |

---

## Running Locally & Running Tests

### 1. Go Backend (`backend/`)
Copy `backend/.env.example` to `backend/.env` and add your AWS DynamoDB credentials if using DynamoDB (otherwise it runs cleanly in local in-memory mode):
```bash
cp backend/.env.example backend/.env
cd backend
go test -race -count=1 ./...
go vet ./...
go run ./cmd/server
```
Or start Postgres + Redis + Backend together via Docker:
```bash
docker compose up --build
```

### 2. Flutter Mobile App (`mobile/`)
```bash
cd mobile
flutter pub get
flutter test -r expanded
flutter analyze --no-pub
flutter run
```
The mobile client defaults to `http://16.4.33.207:8080` in `mobile/lib/services/api_client.dart`. To point at a local server instead, pass `--dart-define=API_BASE=http://10.0.2.2:8080` (Android emulator) or update it inside the app via the **Settings (gear) icon**.

### 3. Python Crowdsourcing Pipeline (`crowdsourcing/`)
```bash
# Run pipeline unit & synthetic end-to-end tests
PYTHONPATH=crowdsourcing/src crowdsourcing/.venv/bin/pytest -v crowdsourcing/tests

# Inspect input telemetry schema in DynamoDB
PYTHONPATH=crowdsourcing/src crowdsourcing/.venv/bin/python -m fogmode_crowdsourcing.inspect_input_table

# Run batch pipeline & map builder
PYTHONPATH=crowdsourcing/src crowdsourcing/.venv/bin/python -m fogmode_crowdsourcing.runner --stations JTJ SBC
```
