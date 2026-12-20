import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fog_mode/services/sensor_service.dart';
import 'package:fog_mode/widgets/location_sensors_card.dart';

class FakeSensorBridge implements SensorPlatformBridge {
  SensorCapabilities capabilities;
  SensorPermissionStatus nextLocationPermissionResult;
  SensorPermissionStatus nextBarometerPermissionResult;
  GpsReading? nextGpsReading;
  BarometerReading? nextBarometerReading;
  bool openedAppSettings = false;
  bool openedLocationSettings = false;
  int barometerPermissionRequests = 0;

  FakeSensorBridge({
    required this.capabilities,
    this.nextLocationPermissionResult = SensorPermissionStatus.granted,
    this.nextBarometerPermissionResult = SensorPermissionStatus.granted,
    this.nextGpsReading,
    this.nextBarometerReading,
  });

  @override
  Future<SensorCapabilities> getCapabilities() async => capabilities;

  @override
  Future<SensorPermissionStatus> requestLocationPermission() async {
    capabilities = SensorCapabilities(
      gpsHardwarePresent: capabilities.gpsHardwarePresent,
      locationServiceEnabled: capabilities.locationServiceEnabled,
      locationPermissionStatus: nextLocationPermissionResult,
      barometerPresent: capabilities.barometerPresent,
      barometerPermissionStatus: capabilities.barometerPermissionStatus,
    );
    return nextLocationPermissionResult;
  }

  @override
  Future<SensorPermissionStatus> requestBarometerPermission() async {
    barometerPermissionRequests++;
    capabilities = SensorCapabilities(
      gpsHardwarePresent: capabilities.gpsHardwarePresent,
      locationServiceEnabled: capabilities.locationServiceEnabled,
      locationPermissionStatus: capabilities.locationPermissionStatus,
      barometerPresent: capabilities.barometerPresent,
      barometerPermissionStatus: nextBarometerPermissionResult,
    );
    return nextBarometerPermissionResult;
  }

  @override
  Future<GpsReading> readGpsAndAltitude() async {
    return nextGpsReading!;
  }

  @override
  Future<BarometerReading> readBarometer() async {
    return nextBarometerReading!;
  }

  @override
  Future<void> startTrackingSession() async {}

  @override
  Future<void> stopTrackingSession() async {}

  @override
  Future<({GpsReading? gps, BarometerReading? barometer})>
      readLatestSample() async =>
          (gps: nextGpsReading, barometer: nextBarometerReading);

  @override
  Future<String?> getOrCreateAnonymousUserId() async => 'anon-test-1';

  @override
  Future<void> openAppSettings() async {
    openedAppSettings = true;
  }

  @override
  Future<void> openLocationSettings() async {
    openedLocationSettings = true;
  }
}

void main() {
  test('requests GPS and barometer when barometer is present and reads both',
      () async {
    final bridge = FakeSensorBridge(
      capabilities: const SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.denied,
        barometerPresent: true,
        barometerPermissionStatus: SensorPermissionStatus.denied,
      ),
      nextGpsReading: GpsReading(
        latitude: 12.9716,
        longitude: 77.5946,
        accuracyMeters: 5.0,
        altitudeMeters: 920.5,
        altitudeAccuracyMeters: 4.0,
        provider: 'gps',
        timestamp: DateTime(2026, 12, 19, 1, 45),
      ),
      nextBarometerReading: BarometerReading(
        available: true,
        pressureHpa: 912.4,
        altitudeMeters: 886.2,
        sensorName: 'BMP380',
        timestamp: DateTime(2026, 12, 19, 1, 45),
      ),
    );

    final service = SensorService(bridge: bridge);
    final snap = await service.requestPermissionsAndRead();

    expect(bridge.barometerPermissionRequests, 1);
    expect(snap.userConsentedGps, isTrue);
    expect(snap.userConsentedBarometer, isTrue);
    expect(snap.gps?.latitude, closeTo(12.9716, 0.0001));
    expect(snap.gps?.altitudeMeters, closeTo(920.5, 0.1));
    expect(snap.barometer?.available, isTrue);
    expect(snap.barometer?.pressureHpa, closeTo(912.4, 0.1));
    expect(snap.bestAltitudeMeters, closeTo(886.2, 0.1));
  });

  test('skips barometer permission and gracefully marks unavailable when absent',
      () async {
    final bridge = FakeSensorBridge(
      capabilities: const SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.denied,
        barometerPresent: false,
        barometerPermissionStatus: SensorPermissionStatus.unavailable,
      ),
      nextGpsReading: GpsReading(
        latitude: 12.5644,
        longitude: 78.5718,
        accuracyMeters: 8.0,
        altitudeMeters: 412.0,
        provider: 'gps',
        timestamp: DateTime(2026, 12, 19, 1, 46),
      ),
    );

    final service = SensorService(bridge: bridge);
    final snap = await service.requestPermissionsAndRead();

    expect(bridge.barometerPermissionRequests, 0);
    expect(snap.userConsentedGps, isTrue);
    expect(snap.userConsentedBarometer, isFalse);
    expect(snap.gps?.altitudeMeters, closeTo(412.0, 0.1));
    expect(snap.barometer?.available, isFalse);
  });

  test('computes barometric altitude from sea-level and lower pressure', () {
    expect(calculateBarometricAltitudeMeters(1013.25), closeTo(0.0, 0.01));
    expect(calculateBarometricAltitudeMeters(912.4), greaterThan(800.0));
  });

  testWidgets('LocationSensorsCard shows readings and handles missing barometer',
      (tester) async {
    final state = LocationAltitudeSnapshot(
      capabilities: const SensorCapabilities(
        gpsHardwarePresent: true,
        locationServiceEnabled: true,
        locationPermissionStatus: SensorPermissionStatus.granted,
        barometerPresent: false,
        barometerPermissionStatus: SensorPermissionStatus.unavailable,
      ),
      userConsentedGps: true,
      userConsentedBarometer: false,
      gps: GpsReading(
        latitude: 12.9716,
        longitude: 77.5946,
        accuracyMeters: 6.0,
        altitudeMeters: 915.4,
        provider: 'gps',
        timestamp: DateTime(2026, 12, 19, 1, 50),
      ),
      barometer: BarometerReading(
        available: false,
        timestamp: DateTime(2026, 12, 19, 1, 50),
      ),
    );

    var refreshed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LocationSensorsCard(
              sensorState: state,
              isReading: false,
              onGrantPermissions: () {},
              onRefresh: () => refreshed = true,
              onRevokeInApp: () {},
              onOpenAppSettings: () {},
              onOpenLocationSettings: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('12.97160, 77.59460'), findsOneWidget);
    expect(find.textContaining('915.4 m'), findsOneWidget);
    expect(find.text('Not present'), findsOneWidget);

    await tester.tap(find.text('Refresh location & altitude'));
    await tester.pump();
    expect(refreshed, isTrue);
  });
}
