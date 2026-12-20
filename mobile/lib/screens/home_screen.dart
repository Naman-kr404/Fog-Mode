import 'dart:async';

import 'package:flutter/material.dart';

import '../crowdsourcing/platform_route_screen.dart';
import '../models/fogmode_models.dart';
import '../services/api_client.dart';
import '../services/footover_bridge_monitor.dart';
import '../services/sensor_service.dart';
import '../services/station_telemetry_collector.dart';
import '../widgets/alert_history_card.dart';
import '../widgets/connection_overview_card.dart';
import '../widgets/location_sensors_card.dart';
import '../widgets/station_platform_map_card.dart';
import '../widgets/status_and_settings_card.dart';
import 'new_trip_screen.dart';
import 'platform_map_editor_screen.dart';

class HomeScreen extends StatefulWidget {
  final SensorService? sensorService;

  const HomeScreen({super.key, this.sensorService});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final FogModeApiClient _api = FogModeApiClient();
  late final SensorService _sensorService;
  late final FootoverBridgeMonitor _bridgeMonitor;
  late final StationTelemetryCollector _telemetryCollector;

  List<Journey> _journeys = [];
  List<Station> _stations = [];
  String? _selectedId;
  JourneySnapshot? _snapshot;

  bool _loadingList = true;
  bool _loadingSnapshot = false;
  bool _refreshingNTES = false;
  bool _savingStatus = false;
  bool _savingPrefs = false;
  String? _loadError;
  String? _refreshError;

  StreamSubscription<FogModeStreamEvent>? _sseSub;
  int _mapVersion = 0;

  LocationAltitudeSnapshot _sensorState = const LocationAltitudeSnapshot(
    capabilities: SensorCapabilities.unknown,
    userConsentedGps: false,
    userConsentedBarometer: false,
  );
  bool _readingSensors = false;
  bool _promptedSensors = false;

  @override
  void initState() {
    super.initState();
    _sensorService = widget.sensorService ?? SensorService();
    _bridgeMonitor = FootoverBridgeMonitor(
      sensorService: _sensorService,
      onSnapshotUpdated: (snap) {
        if (mounted) setState(() => _sensorState = snap);
      },
      onBridgeDetected: () {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('You are on the footover-bridge (altitude +10.0 m reached).'),
          ),
        );
      },
    )..addListener(_onBridgeMonitorChanged);
    _telemetryCollector = StationTelemetryCollector(
      sensorService: _sensorService,
      api: _api,
      onSnapshotUpdated: (snap) {
        if (mounted) setState(() => _sensorState = snap);
      },
    )..addListener(_onTelemetryChanged);
    _loadJourneys();
    _loadStationsForGeofence();
    _initSensors();
  }

  void _onBridgeMonitorChanged() {
    if (_bridgeMonitor.state.hasCompleted &&
        _telemetryCollector.state.bufferedCount > 0) {
      _telemetryCollector.flushNow();
    }
    if (mounted) setState(() {});
  }

  void _onTelemetryChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadStationsForGeofence() async {
    try {
      final stations = await _api.listStations();
      if (!mounted) return;
      _stations = stations;
      _telemetryCollector.updateStations(stations);
      if (_telemetryCollector.state.isEnabled) {
        await _telemetryCollector.evaluateGeofenceAndSample(
          initialSnapshot: _sensorState.gps != null ? _sensorState : null,
        );
      }
    } catch (_) {
      // Backend may be unreachable yet; stations will load on retry.
    }
  }

  Future<void> _initSensors() async {
    try {
      final state = await _sensorService.loadCapabilities();
      if (!mounted) return;
      setState(() => _sensorState = state);

      if (state.userConsentedGps &&
          state.capabilities.locationPermissionStatus ==
              SensorPermissionStatus.granted) {
        await _refreshSensors();
      } else if (!_promptedSensors &&
          state.capabilities.locationPermissionStatus ==
              SensorPermissionStatus.denied) {
        _promptedSensors = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showSensorPermissionDialog();
        });
      }
    } catch (_) {
      // Ignore sensor capability errors on unsupported hosts.
    }
  }

  Future<void> _showSensorPermissionDialog() async {
    final caps = _sensorState.capabilities;
    final allow = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Location & altitude access'),
        content: Text(
          caps.barometerPresent
              ? 'Fog Mode requests permission to access your GPS (location & altitude) and your phone\'s barometer to determine your current coordinates and elevation near railway stations.'
              : 'Fog Mode requests permission to access your GPS (location & altitude) to determine your current coordinates and elevation near railway stations. (No barometer detected on this phone.)',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Allow access'),
          ),
        ],
      ),
    );
    if (allow == true && mounted) {
      await _grantSensorPermissions();
    }
  }

  Future<void> _grantSensorPermissions() async {
    setState(() => _readingSensors = true);
    try {
      final updated = await _sensorService.requestPermissionsAndRead(
        requestGps: true,
        requestBarometerIfPresent: true,
      );
      if (!mounted) return;
      setState(() {
        _sensorState = updated;
        _readingSensors = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _readingSensors = false);
    }
  }

  Future<void> _refreshSensors() async {
    setState(() => _readingSensors = true);
    try {
      final updated = await _sensorService.refreshReadings();
      if (!mounted) return;
      setState(() {
        _sensorState = updated;
        _readingSensors = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _readingSensors = false);
    }
  }

  void _revokeSensorsInApp() {
    _sensorService.revokeInAppAccess();
    setState(() {
      _sensorState = _sensorService.currentState;
    });
  }

  @override
  void dispose() {
    _sseSub?.cancel();
    _bridgeMonitor.removeListener(_onBridgeMonitorChanged);
    _bridgeMonitor.dispose();
    _telemetryCollector.removeListener(_onTelemetryChanged);
    _telemetryCollector.dispose();
    super.dispose();
  }

  Future<void> _loadJourneys() async {
    setState(() {
      _loadingList = true;
      _loadError = null;
    });
    _loadStationsForGeofence();
    try {
      final list = await _api.listJourneys();
      if (!mounted) return;
      String? targetId = _selectedId;
      if (targetId == null || !list.any((j) => j.id == targetId)) {
        targetId = list.isNotEmpty ? list.first.id : null;
      }
      setState(() {
        _journeys = list;
        _selectedId = targetId;
        _loadingList = false;
      });
      if (targetId != null) {
        await _selectJourney(targetId);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString();
        _loadingList = false;
      });
    }
  }

  Future<void> _selectJourney(String journeyId) async {
    setState(() {
      _selectedId = journeyId;
      _loadingSnapshot = true;
      _refreshError = null;
    });
    _subscribeSSE(journeyId);

    try {
      final snap = await _api.getSnapshot(journeyId);
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _loadingSnapshot = false;
      });
      _syncTripTelemetryMetadata(snap);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString();
        _loadingSnapshot = false;
      });
    }
  }

  void _syncTripTelemetryMetadata(JourneySnapshot? snap) {
    final legs = snap?.journey.legs ?? const <JourneyLeg>[];
    final risk = snap?.risk;
    if (legs.isEmpty && risk == null) return;
    final stationCode =
        risk?.transfer.stationCode ?? (legs.isNotEmpty ? legs[0].destinationCode : '');
    final leg2 = legs.length > 1 ? legs[1] : null;
    final targetPlatform =
        risk?.transfer.toPlatform ?? leg2?.platform ?? legs[0].platform;
    _telemetryCollector.updateTripMetadata(
      TripTelemetryMetadata(
        stationCode: stationCode,
        trainNumber: leg2?.trainNumber ?? legs[0].trainNumber,
        platformScheduled: targetPlatform,
        direction: legs.length > 1 ? 'transfer' : 'departing',
      ),
    );
  }

  Future<void> _openRouteGuide() async {
    final snap = _snapshot;
    final risk = snap?.risk;
    final legs = snap?.journey.legs ?? const <JourneyLeg>[];
    final stationCode =
        risk?.transfer.stationCode ?? (legs.isNotEmpty ? legs[0].destinationCode : 'JTJ');
    final toPlatform = risk?.transfer.toPlatform ?? (legs.length > 1 ? legs[1].platform : '5');
    final fromPlatform = risk?.transfer.fromPlatform ?? (legs.isNotEmpty ? legs[0].platform : '');

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PlatformRouteScreen(
          api: _api,
          sensorService: _sensorService,
          initialStations: _stations,
          initialStationCode: stationCode,
          initialTargetPlatform: toPlatform,
          initialFromPlatform: fromPlatform,
        ),
      ),
    );
  }

  void _subscribeSSE(String journeyId) {
    _sseSub?.cancel();
    _sseSub = _api.subscribeJourneyEvents(journeyId).listen(
      (event) {
        if (!mounted || event.payload == null) return;
        if (event.type == 'snapshot') {
          setState(() {
            _snapshot = JourneySnapshot.fromJson(event.payload!);
          });
        } else if (event.type == 'alert') {
          final alert = AlertNotification.fromJson(event.payload!);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${alert.title}: ${alert.message}')),
          );
        }
      },
      onError: (_) {
        // SSE auto-reconnect can be triggered manually via refresh
      },
    );
  }

  Future<void> _openNewTrip() async {
    final created = await Navigator.of(context).push<JourneySnapshot>(
      MaterialPageRoute(builder: (_) => NewTripScreen(api: _api)),
    );
    if (created == null || !mounted) return;
    await _loadJourneys();
    await _selectJourney(created.journey.id);
  }

  Future<void> _openMapEditor(String stationCode, String stationName) async {
    final saved = await Navigator.of(context).push<StationLayout>(
      MaterialPageRoute(
        builder: (_) => PlatformMapEditorScreen(
          api: _api,
          initialStationCode: stationCode,
          initialStationName: stationName,
        ),
      ),
    );
    if (saved == null || !mounted) return;
    setState(() => _mapVersion++);
    if (_selectedId != null) {
      await _selectJourney(_selectedId!);
    }
  }

  Future<void> _refreshNTES() async {
    if (_selectedId == null) return;
    setState(() {
      _refreshingNTES = true;
      _refreshError = null;
    });
    try {
      final snap = await _api.refreshNTES(_selectedId!);
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _refreshingNTES = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshError = e.toString();
        _refreshingNTES = false;
      });
    }
  }

  Future<void> _submitStatus(Map<String, dynamic> input) async {
    if (_selectedId == null) return;
    setState(() => _savingStatus = true);
    try {
      final snap = await _api.submitStatus(_selectedId!, input);
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _savingStatus = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _savingStatus = false);
    }
  }

  Future<void> _updatePreferences(PassengerPreferences prefs) async {
    if (_selectedId == null) return;
    setState(() => _savingPrefs = true);
    try {
      final snap = await _api.updatePreferences(_selectedId!, prefs);
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _savingPrefs = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _savingPrefs = false);
    }
  }

  Future<void> _deleteJourney(String id) async {
    await _api.deleteJourney(id);
    if (!mounted) return;
    _selectedId = null;
    _snapshot = null;
    await _loadJourneys();
  }

  Future<void> _configureBackendUrl() async {
    final controller = TextEditingController(text: _api.baseUrl);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Backend Server URL'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: 'http://10.0.2.2:8080 or http://192.168.1.x:8080',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (updated != null && updated.isNotEmpty) {
      _api.baseUrl = updated;
      await _loadJourneys();
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snapshot;
    final risk = snap?.risk;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Fog Mode',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Platform route guide',
            icon: const Icon(Icons.alt_route),
            onPressed: _openRouteGuide,
          ),
          IconButton(
            tooltip: 'Create platform map',
            icon: const Icon(Icons.map_outlined),
            onPressed: () => _openMapEditor(
              risk?.transfer.stationCode ?? 'JTJ',
              snap?.journey.legs.isNotEmpty == true
                  ? snap!.journey.legs[0].destinationName
                  : 'Jolarpettai Junction',
            ),
          ),
          IconButton(
            tooltip: 'Backend URL',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _configureBackendUrl,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              style: FilledButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _openNewTrip,
              child: const Text('+ New trip'),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadJourneys,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Saved Trips Chips
            if (_journeys.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _journeys.map((j) {
                    final selected = j.id == _selectedId;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InputChip(
                        label: Text(j.title),
                        selected: selected,
                        onSelected: (_) => _selectJourney(j.id),
                        onDeleted: _journeys.length > 1
                            ? () => _deleteJourney(j.id)
                            : null,
                      ),
                    );
                  }).toList(),
                ),
              ),

            const SizedBox(height: 12),

            if (_loadingList || _loadingSnapshot)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_loadError != null) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Could not reach Fog Mode backend (${_api.baseUrl}):\n$_loadError',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF991B1B),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'On a phone: tap Change Backend URL and enter http://<MAC_WIFI_IP>:8080, or run "adb reverse tcp:8080 tcp:8080" on your Mac and tap Retry.',
                      style: TextStyle(
                        fontSize: 11,
                        color: Color(0xFF7F1D1D),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: _configureBackendUrl,
                          child: const Text('Change Backend URL'),
                        ),
                        FilledButton(
                          onPressed: _loadJourneys,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _buildSensorsCard(),
            ] else if (snap != null && risk != null) ...[
              ConnectionOverviewCard(snapshot: snap, api: _api),
              const SizedBox(height: 12),
              StationPlatformMapCard(
                key: ValueKey(
                    '${risk.transfer.stationCode}-$_mapVersion'),
                defaultStationCode: risk.transfer.stationCode,
                defaultStationName: snap.journey.legs.isNotEmpty
                    ? snap.journey.legs[0].destinationName
                    : '',
                fromPlatform: risk.transfer.fromPlatform,
                toPlatform: risk.transfer.toPlatform,
                api: _api,
                onCreateMapClick: _openMapEditor,
              ),
              const SizedBox(height: 12),
              StatusAndSettingsCard(
                journey: snap.journey,
                latestUpdate: snap.latestUpdate,
                stalenessMinutes: risk.stalenessMinutes,
                isRefreshingNTES: _refreshingNTES,
                refreshError: _refreshError,
                isSavingStatus: _savingStatus,
                isSavingPrefs: _savingPrefs,
                onRefreshNTES: _refreshNTES,
                onSubmitStatus: _submitStatus,
                onUpdatePreferences: _updatePreferences,
              ),
              const SizedBox(height: 12),
              _buildSensorsCard(),
              const SizedBox(height: 12),
              AlertHistoryCard(
                notifications: snap.notifications,
                hysteresisDecision: risk.hysteresisDecision,
              ),
            ] else
              _buildSensorsCard(),
          ],
        ),
      ),
    );
  }

  Widget _buildSensorsCard() {
    return LocationSensorsCard(
      sensorState: _sensorState,
      isReading: _readingSensors,
      onGrantPermissions: _grantSensorPermissions,
      onRefresh: _refreshSensors,
      onRevokeInApp: () {
        _telemetryCollector.stopAndFlush();
        _revokeSensorsInApp();
      },
      onOpenAppSettings: _sensorService.openAppSettings,
      onOpenLocationSettings: _sensorService.openLocationSettings,
      bridgeState: _bridgeMonitor.state,
      onStartBridgeTimer: _bridgeMonitor.start,
      onStopBridgeTimer: () {
        _bridgeMonitor.stop();
        _telemetryCollector.flushNow();
      },
      telemetryState: _telemetryCollector.state,
      onStartTelemetry: () => _telemetryCollector.start(),
      onFlushTelemetry: () => _telemetryCollector.flushNow(),
      onStopAndFlushTelemetry: () => _telemetryCollector.stopAndFlush(),
    );
  }
}
