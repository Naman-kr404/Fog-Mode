import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_mode/models/fogmode_models.dart';
import 'package:fog_mode/services/api_client.dart';
import 'package:fog_mode/services/sensor_service.dart';
import 'package:fog_mode/services/station_telemetry_collector.dart';
import 'package:fog_mode/widgets/location_sensors_card.dart';

class _TelemetryBridge implements SensorPlatformBridge {
  final SensorCapabilities capabilities;
  double lat;
  double lon;
  final double gpsAlt = 412.0;
  final double pressureHpa = 968.5;
  int trackingStarts = 0;
  int trackingStops = 0;

  _TelemetryBridge({
    required this.capabilities,
    required this.lat,
    required this.lon,
  });

  @override
  Future<SensorCapabilities> getCapabilities() async => capabilities;

  @override
  Future<SensorPermissionStatus> requestLocationPermission() async =>
      capabilities.locationPermissionStatus;

  @override
  Future<SensorPermissionStatus> requestBarometerPermission() async =>
      capabilities.barometerPermissionStatus;

  @override
  Future<GpsReading> readGpsAndAltitude() async => GpsReading(
        latitude: lat,
        longitude: lon,
        accuracyMeters: 5.0,
        altitudeMeters: gpsAlt,
        provider: 'gps',
        timestamp: DateTime(2026, 12, 19, 15, 50),
      );

  @override
  Future<BarometerReading> readBarometer() async => BarometerReading(
        available: capabilities.barometerPresent,
        pressureHpa: capabilities.barometerPresent ? pressureHpa : null,
        altitudeMeters: capabilities.barometerPresent
            ? calculateBarometricAltitudeMeters(pressureHpa)
            : null,
        sensorName: 'TestBaro',
        timestamp: DateTime(2026, 12, 19, 15, 50),
      );

  @override
  Future<void> startTrackingSession() async {
    trackingStarts++;
  }

  @override
  Future<void> stopTrackingSession() async {
    trackingStops++;
  }

  @override
  Future<({GpsReading? gps, BarometerReading? barometer})>
      readLatestSample() async =>
          (gps: await readGpsAndAltitude(), barometer: await readBarometer());

  @override
  Future<String?> getOrCreateAnonymousUserId() async => 'anon-test-3';

  @override
  Future<void> openAppSettings() async {}

  @override
  Future<void> openLocationSettings() async {}
}

void main() {
  const jtjStation = Station(
    id: 'st-jtj',
    code: 'JTJ',
    name: 'Jolarpettai Junction',
    latitude: 12.5698,
    longitude: 78.5736,
    platformCount: 5,
    hasFootbridge: true,
    hasUnderpass: false,
  );

  test('does not collect 1Hz samples when outside station geofence', () async {
    final bridge = _TelemetryBridge(
      capabilities: const SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.granted,
        barometerPresent: true,
        barometerPermissionStatus: SensorPermissionStatus.granted,
      ),
      // ~120 km away (Bengaluru)
      lat: 12.9781,
      lon: 77.5714,
    );

    final uploaded = <Map<String, dynamic>>[];
    final collector = StationTelemetryCollector(
      sensorService: SensorService(bridge: bridge),
      api: FogModeApiClient(baseUrl: 'http://localhost:8080'),
      sampleInterval: const Duration(hours: 1),
      geofenceCheckInterval: const Duration(hours: 1),
      uploader: (payload) async {
        uploaded.add(payload);
        return const TelemetryBatchReceipt(
          stored: true,
          table: 'dynamodb:station_telemetry',
          stationCode: 'JTJ',
          chunkId: 'c1',
          sampleCount: 0,
          expiresAt: 1800000000,
        );
      },
    );

    await collector.start(stations: const [jtjStation]);
    expect(collector.state.isInsideGeofence, isFalse);
    expect(collector.state.isCollecting1Hz, isFalse);
    expect(bridge.trackingStarts, 0);

    await collector.collectOneSecondTick();
    expect(collector.state.bufferedCount, 0);
    expect(uploaded, isEmpty);

    await collector.stopAndFlush();
    collector.dispose();
  });

  test(
      'buffers 1s GPS + barometer inside geofence, uploads 60s batch, and flushes on station exit',
      () async {
    final bridge = _TelemetryBridge(
      capabilities: const SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.granted,
        barometerPresent: true,
        barometerPermissionStatus: SensorPermissionStatus.granted,
      ),
      lat: 12.5700, // ~25m from JTJ
      lon: 78.5738,
    );

    final uploaded = <Map<String, dynamic>>[];
    var tick = DateTime.utc(2026, 12, 19, 10, 0, 0);
    final collector = StationTelemetryCollector(
      sensorService: SensorService(bridge: bridge),
      api: FogModeApiClient(baseUrl: 'http://localhost:8080'),
      batchSize: 60,
      sampleInterval: const Duration(hours: 1),
      geofenceCheckInterval: const Duration(hours: 1),
      clock: () {
        tick = tick.add(const Duration(seconds: 1));
        return tick;
      },
      uploader: (payload) async {
        uploaded.add(payload);
        final count = (payload['samples'] as List).length;
        return TelemetryBatchReceipt(
          stored: true,
          table: 'dynamodb:station_telemetry',
          stationCode: payload['station_code'] as String,
          chunkId: 'chunk-${uploaded.length}',
          sampleCount: count,
          expiresAt: 1800000000,
        );
      },
    );

    await collector.start(stations: const [jtjStation]);
    expect(collector.state.isInsideGeofence, isTrue);
    expect(collector.state.isCollecting1Hz, isTrue);
    expect(bridge.trackingStarts, 1);

    // Collect 59 seconds -> stays buffered locally, 0 HTTP calls
    for (var i = 0; i < 59; i++) {
      await collector.collectOneSecondTick();
    }
    expect(collector.state.bufferedCount, 59);
    expect(uploaded, isEmpty);

    // 60th second triggers single batch upload of 60 samples
    await collector.collectOneSecondTick();
    expect(uploaded.length, 1);
    expect((uploaded[0]['samples'] as List).length, 60);
    expect(uploaded[0]['station_code'], 'JTJ');
    expect(collector.state.bufferedCount, 0);
    expect(collector.state.uploadedSamplesCount, 60);

    // Collect 5 more seconds, then leave station geofence -> auto-flushes the 5 samples
    for (var i = 0; i < 5; i++) {
      await collector.collectOneSecondTick();
    }
    expect(collector.state.bufferedCount, 5);

    bridge.lat = 12.9781; // Leave JTJ geofence
    bridge.lon = 77.5714;
    await collector.collectOneSecondTick();

    expect(collector.state.isInsideGeofence, isFalse);
    expect(collector.state.isCollecting1Hz, isFalse);
    expect(bridge.trackingStops, 1);
    expect(uploaded.length, 2);
    expect((uploaded[1]['samples'] as List).length, 5);
    expect(collector.state.uploadedSamplesCount, 65);
    expect(collector.state.destinationTable, 'dynamodb:station_telemetry');

    collector.dispose();
  });

  test('retains buffered samples on failed upload and flushes on stopAndFlush',
      () async {
    final bridge = _TelemetryBridge(
      capabilities: const SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.granted,
        barometerPresent: false,
        barometerPermissionStatus: SensorPermissionStatus.unavailable,
      ),
      lat: 12.5699,
      lon: 78.5737,
    );

    var failUpload = true;
    final uploaded = <int>[];
    final collector = StationTelemetryCollector(
      sensorService: SensorService(bridge: bridge),
      api: FogModeApiClient(baseUrl: 'http://localhost:8080'),
      batchSize: 30,
      sampleInterval: const Duration(hours: 1),
      geofenceCheckInterval: const Duration(hours: 1),
      uploader: (payload) async {
        if (failUpload) throw Exception('temporary offline');
        final count = (payload['samples'] as List).length;
        uploaded.add(count);
        return TelemetryBatchReceipt(
          stored: true,
          table: 'dynamodb:station_telemetry',
          stationCode: 'JTJ',
          chunkId: 'retry-1',
          sampleCount: count,
          expiresAt: 1800000000,
        );
      },
    );

    await collector.start(stations: const [jtjStation]);
    for (var i = 0; i < 10; i++) {
      await collector.collectOneSecondTick();
    }
    await collector.flushNow();
    // Preserved locally when offline
    expect(collector.state.bufferedCount, 10);
    expect(collector.state.lastError, isNotNull);

    // Comes back online and user stops timer / telemetry -> flushes 10 samples
    failUpload = false;
    await collector.stopAndFlush();
    expect(uploaded, [10]);
    expect(collector.state.bufferedCount, 0);
    expect(collector.state.isEnabled, isFalse);

    collector.dispose();
  });

  testWidgets('LocationSensorsCard shows crowdsourcing geofence & DynamoDB status',
      (tester) async {
    const sensorState = LocationAltitudeSnapshot(
      capabilities: SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.granted,
        barometerPresent: true,
        barometerPermissionStatus: SensorPermissionStatus.granted,
      ),
      userConsentedGps: true,
      userConsentedBarometer: true,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LocationSensorsCard(
              sensorState: sensorState,
              isReading: false,
              onGrantPermissions: _noop,
              onRefresh: _noop,
              onRevokeInApp: _noop,
              onOpenAppSettings: _noop,
              onOpenLocationSettings: _noop,
              telemetryState: TelemetryCollectorState(
                isEnabled: true,
                isCollecting1Hz: true,
                isInsideGeofence: true,
                nearestStation: jtjStation,
                distanceToStationMeters: 210,
                bufferedCount: 42,
                batchTargetCount: 60,
                uploadedSamplesCount: 120,
                uploadedChunksCount: 2,
                destinationTable: 'dynamodb:station_telemetry',
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('1Hz active'), findsOneWidget);
    expect(find.textContaining('Inside JTJ'), findsOneWidget);
    expect(
      find.textContaining('Buffered: 42 / 60s · Uploaded: 120 pts (2 gzip batches)'),
      findsOneWidget,
    );
    expect(find.textContaining('DynamoDB: dynamodb:station_telemetry'), findsOneWidget);
  });
}

void _noop() {}
