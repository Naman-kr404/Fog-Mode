# Fog Mode — Flutter Mobile App

Cross-platform Android / iOS Flutter client for Fog Mode, sharing the same Go REST + SSE backend (`../backend`).

## Features Included
- **Trip Management & NTES Lookup** (`lib/screens/new_trip_screen.dart`): Enter Train 1 and Train 2 numbers + dates to fetch stops, scheduled times, live delays, and common interchange stations from NTES.
- **Connection Verdict & Alternate Trains** (`lib/widgets/connection_overview_card.dart`): Displays risk level, miss probability %, net margin `M = D - A - (T + B)`, Best/Expected/Worst arrival range, and inline **Look up later trains** sorted earliest-first from NTES.
- **Live NTES Refresh, Manual Delay & Walking Assumptions** (`lib/widgets/status_and_settings_card.dart`): Refresh live NTES delays, test manual delays/staleness, and configure walking speed & safety buffer.
- **Station Platform Map Viewer & Crowd Verification** (`lib/widgets/station_platform_map_card.dart`): Renders user-created station maps with `Train 1` / `Train 2` platform highlights + dashed walking arrow, empty-state prompt when no map exists, and **"Is the platform map shown correct?"** (`Yes` / `No` + note) persisted to DynamoDB.
- **Draggable Platform Map Creator** (`lib/screens/platform_map_editor_screen.dart`): Touch-drag rectangular platform boxes, footbridges, underpasses, and entrances with `10px` grid snapping, number/label/size/rotate/delete controls, and save to DynamoDB.
- **Live SSE Alerts** (`lib/screens/home_screen.dart`, `lib/services/api_client.dart`).

## Running Locally
1. Install the Flutter SDK if not already installed:
   ```bash
   brew install --cask flutter
   flutter doctor
   ```
2. Generate platform runner folders (`android/`, `ios/`) and fetch dependencies inside `mobile/`:
   ```bash
   cd mobile
   flutter create .
   flutter pub get
   ```
3. Start the Go backend (`cd ../backend && go run ./cmd/server`).
4. Run the Flutter app:
   - **Android Emulator** (uses `http://10.0.2.2:8080` automatically):
     ```bash
     flutter run
     ```
   - **iOS Simulator / macOS** (uses `http://localhost:8080` automatically):
     ```bash
     flutter run
     ```
   - **Physical Phone** (tap the gear icon in the top bar or pass `--dart-define`):
     ```bash
     flutter run --dart-define=API_BASE=http://<YOUR_MAC_LAN_IP>:8080
     ```
