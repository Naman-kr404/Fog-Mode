import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_mode/services/footover_bridge_monitor.dart';
import 'package:fog_mode/services/sensor_service.dart';
import 'package:fog_mode/widgets/location_sensors_card.dart';

class _AltitudeSequenceBridge implements SensorPlatformBridge {
  final SensorCapabilities capabilities;
  final List<double> barometerAltitudes;
  final List<double> gpsAltitudes;
  int _baroIdx = 0;
  int _gpsIdx = 0;

  _AltitudeSequenceBridge({
    required this.capabilities,
    this.barometerAltitudes = const [],
    this.gpsAltitudes = const [],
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
  Future<GpsReading> readGpsAndAltitude() async {
    final alt = gpsAltitudes[_gpsIdx < gpsAltitudes.length
        ? _gpsIdx++
        : gpsAltitudes.length - 1];
    return GpsReading(
      latitude: 12.5644,
      longitude: 78.5718,
      accuracyMeters: 5.0,
      altitudeMeters: alt,
      provider: 'gps',
      timestamp: DateTime(2026, 12, 19, 1, 55),
    );
  }

  @override
  Future<BarometerReading> readBarometer() async {
    final alt = barometerAltitudes[_baroIdx < barometerAltitudes.length
        ? _baroIdx++
        : barometerAltitudes.length - 1];
    return BarometerReading(
      available: true,
      pressureHpa: 912.0,
      altitudeMeters: alt,
      sensorName: 'TestBaro',
      timestamp: DateTime(2026, 12, 19, 1, 55),
    );
  }

  @override
  Future<void> startTrackingSession() async {}

  @override
  Future<void> stopTrackingSession() async {}

  @override
  Future<({GpsReading? gps, BarometerReading? barometer})>
      readLatestSample() async =>
          (gps: await readGpsAndAltitude(), barometer: await readBarometer());

  @override
  Future<String?> getOrCreateAnonymousUserId() async => 'anon-test-2';

  @override
  Future<void> openAppSettings() async {}

  @override
  Future<void> openLocationSettings() async {}
}

void main() {
  test('defaults to 3-minute timer and detects footover-bridge at +10.0m',
      () async {
    final bridge = _AltitudeSequenceBridge(
      capabilities: const SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.granted,
        barometerPresent: true,
        barometerPermissionStatus: SensorPermissionStatus.granted,
      ),
      barometerAltitudes: [900.0, 904.5, 910.2, 909.8],
      gpsAltitudes: [915.0],
    );

    final service = SensorService(bridge: bridge);
    var detectedCalls = 0;
    final monitor = FootoverBridgeMonitor(
      sensorService: service,
      tickInterval: const Duration(milliseconds: 20),
      sampleInterval: const Duration(hours: 1),
      onBridgeDetected: () => detectedCalls++,
    );

    expect(monitor.duration, const Duration(minutes: 3));
    expect(monitor.state.remaining, const Duration(minutes: 3));

    await monitor.start();
    expect(monitor.state.isRunning, isTrue);
    expect(monitor.state.source, AltitudeTrackingSource.barometer);
    expect(monitor.state.baselineAltitudeMeters, closeTo(900.0, 0.01));
    expect(monitor.state.relativeChangeMeters, closeTo(0.0, 0.01));
    expect(monitor.state.isOnFootoverBridge, isFalse);

    await monitor.sampleNow();
    expect(monitor.state.relativeChangeMeters, closeTo(4.5, 0.01));
    expect(monitor.state.isOnFootoverBridge, isFalse);

    await monitor.sampleNow();
    expect(monitor.state.relativeChangeMeters, closeTo(10.2, 0.01));
    expect(monitor.state.peakChangeMeters, closeTo(10.2, 0.01));
    expect(monitor.state.isOnFootoverBridge, isTrue);
    expect(detectedCalls, 1);

    // Even if user stops or altitude settles slightly lower, detection remains true
    await monitor.sampleNow();
    expect(monitor.state.isOnFootoverBridge, isTrue);
    expect(detectedCalls, 1);

    monitor.stop();
    expect(monitor.state.isRunning, isFalse);
    monitor.dispose();
  });

  test('falls back to GPS altitude and completes timer when climb < 10m',
      () async {
    final bridge = _AltitudeSequenceBridge(
      capabilities: const SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.granted,
        barometerPresent: false,
        barometerPermissionStatus: SensorPermissionStatus.unavailable,
      ),
      gpsAltitudes: [400.0, 405.0],
    );

    final service = SensorService(bridge: bridge);
    final monitor = FootoverBridgeMonitor(
      sensorService: service,
      duration: const Duration(milliseconds: 60),
      tickInterval: const Duration(milliseconds: 20),
      sampleInterval: const Duration(milliseconds: 25),
    );

    await monitor.start();
    expect(monitor.state.source, AltitudeTrackingSource.gps);

    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(monitor.state.isRunning, isFalse);
    expect(monitor.state.hasCompleted, isTrue);
    expect(monitor.state.remaining, Duration.zero);
    expect(monitor.state.peakChangeMeters, closeTo(5.0, 0.01));
    expect(monitor.state.isOnFootoverBridge, isFalse);

    monitor.dispose();
  });

  testWidgets(
      'LocationSensorsCard triggers 3-min timer button and shows footover-bridge message',
      (tester) async {
    const baseState = LocationAltitudeSnapshot(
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

    var started = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LocationSensorsCard(
              sensorState: baseState,
              isReading: false,
              onGrantPermissions: () {},
              onRefresh: () {},
              onRevokeInApp: () {},
              onOpenAppSettings: () {},
              onOpenLocationSettings: () {},
              bridgeState: const FootoverBridgeState(
                isRunning: true,
                remaining: Duration(minutes: 2, seconds: 15),
                source: AltitudeTrackingSource.barometer,
                baselineAltitudeMeters: 900.0,
                currentAltitudeMeters: 910.5,
                relativeChangeMeters: 10.5,
                peakChangeMeters: 10.5,
                isOnFootoverBridge: true,
              ),
              onStartBridgeTimer: () => started = true,
              onStopBridgeTimer: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('You are on the footover-bridge'), findsOneWidget);
    expect(find.text('Relative change: +10.5 m'), findsOneWidget);
    expect(find.text('02:15'), findsOneWidget);
    expect(started, isFalse);

    // Also verify button click when idle
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LocationSensorsCard(
              sensorState: baseState,
              isReading: false,
              onGrantPermissions: () {},
              onRefresh: () {},
              onRevokeInApp: () {},
              onOpenAppSettings: () {},
              onOpenLocationSettings: () {},
              bridgeState: const FootoverBridgeState(),
              onStartBridgeTimer: () => started = true,
              onStopBridgeTimer: () {},
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Start 3-min footover-bridge timer'));
    await tester.pump();
    expect(started, isTrue);
  });
}
