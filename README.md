# Fog Mode — Train Connection Risk & Crowdsourced Platform Navigator

Fog Mode helps railway passengers avoid missing connecting trains when their first train is delayed—combining probabilistic connection-risk alerts with a **Flutter mobile GPS + barometer crowdsourcing & footover-bridge navigation system** backed by Go, Python, and AWS DynamoDB.

## Download & Try the Android App

- **Direct APK Download:** [**Download `fog-mode.apk`**](https://github.com/Naman-kr404/Fog-Mode/raw/main/releases/fog-mode.apk) *(or view [releases/fog-mode.apk](releases/fog-mode.apk))*
- **Install on Android:** Open the downloaded `.apk` on your Android phone and allow **Install unknown apps** if prompted.
- **No Mac setup required:** The APK connects automatically to the live AWS EC2 backend (`http://16.4.33.207:8080`). You can also switch backend URLs anytime from the **Settings (gear) icon** in the app.
- **iOS users:** Open `mobile/ios/Runner.xcworkspace` in Xcode on macOS, sign with your Apple ID, and run `flutter run --release` from `mobile/` (`Info.plist` includes GPS, barometer, and EC2 network permissions).

## Architecture

```text
Flutter Mobile App (mobile/) — Android / iOS
 ├── Connection Risk Dashboard (+ New trip, Margin, Alerts, Later NTES Trains)
 ├── Station Platform Map Builder & Green/Red Combined Verification Viewer
 ├── Native GPS + Barometer Sensors (3-min +10 m Footover Bridge Detector)
 └── 1.5 km Geofenced 1 Hz Collector -> Gzipped 60s Batches + Step-by-Step Platform Route
        │
        │  REST + Live Server-Sent Events (SSE)
        ▼
Go + Gin Backend (backend/cmd/server)
 ├── api/          REST endpoints, telemetry batch ingestion, SSE stream
 ├── ntes/         Live NTES status & alternative trains lookup
 ├── risk/         Transfer calculator, Connection Risk Engine, Alert Hysteresis
 ├── domain/       Green/Red manual + crowdsourced map combiner
 └── repository/   AWS DynamoDB stores + PostgreSQL / In-memory + Redis cache
        ▲
        │  AWS DynamoDB (station_telemetry, station_layouts, crowdsourced_map)
        │
Python Crowdsourcing Pipeline (crowdsourcing/)
 └── Relative altitude filtering, level-event extraction, DBSCAN clustering & map builder
```

## Core Risk & Navigation Model

1. **Platform Transfer Time (`T + B`)**:
   - Uses station transfer estimates (`footbridge`, `underpass`, `island_platform`) when platforms are known, or conservative station-size fallbacks when platforms are unannounced.
   - Adjusts for walking pace (`fast`, `normal`, `luggage`, `assisted`), heavy luggage (`+2 min`), step-free access (`+3 min`), and safety buffer `B`.

2. **Connection Margin (`M`) & Miss Probability**:
   - Computes $M = D - A - T - B$ (departure minus expected arrival, transfer time, and safety buffer).
   - Models arrival uncertainty ($\sigma$), widening $\sigma$ when status updates go stale or platforms remain unconfirmed, and calculates tail $P(\text{miss})$.

3. **Alert Hysteresis**:
   - Suppresses premature `medium` alerts when departure is $> 120$ min away unless risk is clearly elevated.
   - Requires miss probability to drop 10 percentage points below a tier's entry threshold before de-escalating.

4. **Crowdsourced Platform & Footover Bridge Navigation**:
   - Mobile clients collect opt-in GPS and barometric pressure samples inside a 1.5 km station geofence and detect `+10 m` footover-bridge climbs.
   - The Python pipeline clusters multi-user events into `station_layouts` and `crowdsourced_map` coordinates (`crowdsourcing/`), which the backend combines with user-created `station_map` layouts (green = verified match, red = unverified).

## Quick Start

### 1. Backend & AWS DynamoDB
Copy `backend/.env.example` to `backend/.env` and configure your AWS credentials (`AWS_REGION`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, DynamoDB table names, and `LAYOUT_STORAGE=dynamodb`):
```bash
cp backend/.env.example backend/.env
cd backend
go test -count=1 ./...
go run ./cmd/server
```

### 2. Mobile App (Flutter)
```bash
cd mobile
flutter pub get
flutter test -r expanded
flutter run
```
The mobile app defaults to the live EC2 backend (`http://16.4.33.207:8080`) in `mobile/lib/services/api_client.dart`. To test against a local backend instead, pass `--dart-define=API_BASE=http://10.0.2.2:8080` (Android emulator) or change the URL in-app via the **Settings (gear) icon**. Grant GPS and barometer permissions when prompted.

### 3. Crowdsourcing Pipeline (Python)
```bash
PYTHONPATH=crowdsourcing/src crowdsourcing/.venv/bin/pytest -v crowdsourcing/tests
```

## API Endpoints

| Method | Path | Description |
| --- | --- | --- |
| `GET` | `/health` | Service health check |
| `GET` | `/api/v1/stations` | List station metadata |
| `GET` | `/api/v1/journeys` | List saved trips |
| `POST` | `/api/v1/journeys` | Create a new connecting trip |
| `GET` | `/api/v1/journeys/:id` | Get full `JourneySnapshot` |
| `DELETE` | `/api/v1/journeys/:id` | Delete a trip |
| `POST` | `/api/v1/journeys/:id/status` | Submit updated delay, platform, or staleness status |
| `POST` | `/api/v1/journeys/:id/refresh` | Refresh live NTES running status |
| `GET` | `/api/v1/journeys/:id/alternatives` | Look up later NTES connecting trains |
| `PUT` | `/api/v1/journeys/:id/preferences` | Update walking speed, luggage, and safety buffer |
| `GET` | `/api/v1/journeys/:id/events` | Subscribe to live SSE snapshot & alert events |
| `PUT` | `/api/v1/stations/:code/layout` | Save user-created platform map to DynamoDB |
| `GET` | `/api/v1/stations/:code/combined-map` | Fetch green/red verified station map |
| `POST` | `/api/v1/telemetry/batch` | Ingest 60s batched GPS + barometer telemetry (7-day TTL) |
| `GET` | `/api/v1/stations/:code/navigation` | Fetch step-by-step crowdsourced platform route |
