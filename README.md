# Fog Mode — Train Connection Risk & Transfer Checker

Fog Mode calculates whether a passenger will make a connecting train when their first train is delayed, accounting for platform-to-platform walking time, walking speed/luggage, telemetry staleness, and alert hysteresis.

## Architecture

```text
React + TypeScript + Tailwind CSS + TanStack Query
        │  REST + Live Server-Sent Events (SSE)
        ▼
Go + Gin Backend (cmd/server)
 ├── api/          REST endpoints & SSE event stream
 ├── service/      JourneyService, NotificationService
 ├── risk/         Transfer calculator, Connection Risk Engine, Alert Hysteresis
 ├── repository/   In-memory seeded store + PostgreSQL (pgx/v5) store
 └── cache/        In-memory cache + Redis (go-redis/v9) cache
```

## Core Risk & Hysteresis Model

1. **Platform Transfer Time (`T + B`)**:
   - Uses station transfer estimates (`footbridge`, `underpass`, `island_platform`) when platforms are known, or conservative station-size fallbacks when platforms are unknown.
   - Adjusts for walking pace (`fast`, `normal`, `luggage`, `assisted`), heavy luggage (`+2 min`), step-free access (`+3 min`), and safety buffer `B`.

2. **Connection Margin (`M`)**:
   $$M = D - A - T - B$$

3. **Uncertainty (`σ`) & Miss Probability**:
   - Models arrival error $\varepsilon \sim \mathcal{N}(0, \sigma^2)$, widening $\sigma$ when status updates are stale or unavailable, delay is increasing, or platforms are unconfirmed.
   - Computes $P(\text{miss}) = \frac{1}{2}\operatorname{erfc}\!\left(\frac{M}{\sigma\sqrt{2}}\right)$ and Best / Expected / Worst arrival projections.

4. **Alert Hysteresis**:
   - Suppresses premature `medium` alerts when departure is $> 120$ min away.
   - Requires miss probability to drop 10 percentage points below a tier's entry threshold before de-escalating.

## Quick Start

### Backend
```bash
cd backend
go test -v ./...
go run ./cmd/server
```

### Storing Station Platform Maps in AWS DynamoDB
Copy `backend/.env.example` to `backend/.env` and fill in your AWS credentials:
```bash
cp backend/.env.example backend/.env
```
Set:
- `AWS_REGION` (e.g., `ap-south-1`)
- `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`
- `DYNAMODB_LAYOUTS_TABLE=fogmode_station_layouts` (auto-created on startup when `DYNAMODB_AUTO_CREATE_TABLE=true`)
- `LAYOUT_STORAGE=dynamodb`

### Frontend
```bash
cd frontend
npm install
npm run dev
```
Open `http://localhost:5173`.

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
| `PUT` | `/api/v1/journeys/:id/preferences` | Update walking speed, luggage, and safety buffer |
| `GET` | `/api/v1/journeys/:id/events` | Subscribe to live SSE snapshot & alert events |
