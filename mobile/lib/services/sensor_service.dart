import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum SensorPermissionStatus {
  granted,
  denied,
  deniedForever,
  unavailable,
}

SensorPermissionStatus parseSensorPermissionStatus(String? raw) {
  switch (raw) {
    case 'granted':
      return SensorPermissionStatus.granted;
    case 'deniedForever':
      return SensorPermissionStatus.deniedForever;
    case 'unavailable':
      return SensorPermissionStatus.unavailable;
    default:
      return SensorPermissionStatus.denied;
  }
}

/// Computes standard-atmosphere barometric altitude in meters from pressure in hPa.
double calculateBarometricAltitudeMeters(double pressureHpa) {
  if (pressureHpa <= 0) return 0;
  return 44330.0 * (1.0 - math.pow(pressureHpa / 1013.25, 1.0 / 5.255));
}

class SensorCapabilities {
  final bool gpsHardwarePresent;
  final bool locationServiceEnabled;
  final SensorPermissionStatus locationPermissionStatus;
  final bool barometerPresent;
  final SensorPermissionStatus barometerPermissionStatus;

  const SensorCapabilities({
    required this.gpsHardwarePresent,
    required this.locationServiceEnabled,
    required this.locationPermissionStatus,
    required this.barometerPresent,
    required this.barometerPermissionStatus,
  });

  factory SensorCapabilities.fromMap(Map<Object?, Object?> map) {
    return SensorCapabilities(
      gpsHardwarePresent: map['gpsHardwarePresent'] == true,
      locationServiceEnabled: map['locationServiceEnabled'] == true,
      locationPermissionStatus: parseSensorPermissionStatus(
        map['locationPermissionStatus'] as String?,
      ),
      barometerPresent: map['barometerPresent'] == true,
      barometerPermissionStatus: parseSensorPermissionStatus(
        map['barometerPermissionStatus'] as String?,
      ),
    );
  }

  static const SensorCapabilities unknown = SensorCapabilities(
    gpsHardwarePresent: false,
    locationServiceEnabled: false,
    locationPermissionStatus: SensorPermissionStatus.denied,
    barometerPresent: false,
    barometerPermissionStatus: SensorPermissionStatus.unavailable,
  );
}

class GpsReading {
  final double latitude;
  final double longitude;
  final double? accuracyMeters;
  final double? speedMps;
  final double? altitudeMeters;
  final double? altitudeAccuracyMeters;
  final String provider;
  final DateTime timestamp;

  const GpsReading({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
    this.speedMps,
    this.altitudeMeters,
    this.altitudeAccuracyMeters,
    required this.provider,
    required this.timestamp,
  });

  factory GpsReading.fromMap(Map<Object?, Object?> map) {
    final tsMs = (map['timestampMs'] as num?)?.toInt();
    return GpsReading(
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      accuracyMeters: (map['accuracyMeters'] as num?)?.toDouble(),
      speedMps: (map['speedMps'] as num?)?.toDouble(),
      altitudeMeters: (map['altitudeMeters'] as num?)?.toDouble(),
      altitudeAccuracyMeters:
          (map['altitudeAccuracyMeters'] as num?)?.toDouble(),
      provider: (map['provider'] as String?) ?? 'unknown',
      timestamp: tsMs != null
          ? DateTime.fromMillisecondsSinceEpoch(tsMs)
          : DateTime.now(),
    );
  }
}

class BarometerReading {
  final bool available;
  final double? pressureHpa;
  final double? altitudeMeters;
  final double? relativeAltitudeMeters;
  final String? sensorName;
  final DateTime timestamp;

  const BarometerReading({
    required this.available,
    this.pressureHpa,
    this.altitudeMeters,
    this.relativeAltitudeMeters,
    this.sensorName,
    required this.timestamp,
  });

  factory BarometerReading.fromMap(Map<Object?, Object?> map) {
    final available = map['available'] == true;
    final pressureHpa = (map['pressureHpa'] as num?)?.toDouble();
    final rawAlt = (map['altitudeMeters'] as num?)?.toDouble();
    final computedAlt = rawAlt ??
        (pressureHpa != null
            ? calculateBarometricAltitudeMeters(pressureHpa)
            : null);
    final tsMs = (map['timestampMs'] as num?)?.toInt();

    return BarometerReading(
      available: available,
      pressureHpa: pressureHpa,
      altitudeMeters: computedAlt,
      relativeAltitudeMeters:
          (map['relativeAltitudeMeters'] as num?)?.toDouble(),
      sensorName: map['sensorName'] as String?,
      timestamp: tsMs != null
          ? DateTime.fromMillisecondsSinceEpoch(tsMs)
          : DateTime.now(),
    );
  }
}

class LocationAltitudeSnapshot {
  final SensorCapabilities capabilities;
  final bool userConsentedGps;
  final bool userConsentedBarometer;
  final GpsReading? gps;
  final BarometerReading? barometer;
  final String? gpsError;
  final String? barometerError;

  const LocationAltitudeSnapshot({
    required this.capabilities,
    required this.userConsentedGps,
    required this.userConsentedBarometer,
    this.gps,
    this.barometer,
    this.gpsError,
    this.barometerError,
  });

  double? get bestAltitudeMeters => barometer?.altitudeMeters ?? gps?.altitudeMeters;

  LocationAltitudeSnapshot copyWith({
    SensorCapabilities? capabilities,
    bool? userConsentedGps,
    bool? userConsentedBarometer,
    GpsReading? gps,
    BarometerReading? barometer,
    String? gpsError,
    String? barometerError,
    bool clearGps = false,
    bool clearBarometer = false,
    bool clearGpsError = false,
    bool clearBarometerError = false,
  }) {
    return LocationAltitudeSnapshot(
      capabilities: capabilities ?? this.capabilities,
      userConsentedGps: userConsentedGps ?? this.userConsentedGps,
      userConsentedBarometer:
          userConsentedBarometer ?? this.userConsentedBarometer,
      gps: clearGps ? null : (gps ?? this.gps),
      barometer: clearBarometer ? null : (barometer ?? this.barometer),
      gpsError: clearGpsError ? null : (gpsError ?? this.gpsError),
      barometerError: clearBarometerError
          ? null
          : (barometerError ?? this.barometerError),
    );
  }
}

abstract interface class SensorPlatformBridge {
  Future<SensorCapabilities> getCapabilities();
  Future<SensorPermissionStatus> requestLocationPermission();
  Future<SensorPermissionStatus> requestBarometerPermission();
  Future<GpsReading> readGpsAndAltitude();
  Future<BarometerReading> readBarometer();
  Future<void> startTrackingSession();
  Future<void> stopTrackingSession();
  Future<({GpsReading? gps, BarometerReading? barometer})> readLatestSample();
  Future<String?> getOrCreateAnonymousUserId();
  Future<void> openAppSettings();
  Future<void> openLocationSettings();
}

class MethodChannelSensorBridge implements SensorPlatformBridge {
  static const MethodChannel _channel =
      MethodChannel('com.example.fog_mode/sensors');

  bool get _isSupportedMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Future<SensorCapabilities> getCapabilities() async {
    if (!_isSupportedMobilePlatform) {
      return SensorCapabilities.unknown;
    }
    final res =
        await _channel.invokeMapMethod<Object?, Object?>('getSensorCapabilities');
    if (res == null) return SensorCapabilities.unknown;
    return SensorCapabilities.fromMap(res);
  }

  @override
  Future<SensorPermissionStatus> requestLocationPermission() async {
    if (!_isSupportedMobilePlatform) return SensorPermissionStatus.unavailable;
    final raw = await _channel.invokeMethod<String>('requestLocationPermission');
    return parseSensorPermissionStatus(raw);
  }

  @override
  Future<SensorPermissionStatus> requestBarometerPermission() async {
    if (!_isSupportedMobilePlatform) return SensorPermissionStatus.unavailable;
    final raw =
        await _channel.invokeMethod<String>('requestBarometerPermission');
    return parseSensorPermissionStatus(raw);
  }

  @override
  Future<GpsReading> readGpsAndAltitude() async {
    final res =
        await _channel.invokeMapMethod<Object?, Object?>('readGpsAndAltitude');
    if (res == null) {
      throw PlatformException(
        code: 'EMPTY_RESPONSE',
        message: 'No GPS reading returned from device.',
      );
    }
    return GpsReading.fromMap(res);
  }

  @override
  Future<BarometerReading> readBarometer() async {
    final res = await _channel.invokeMapMethod<Object?, Object?>('readBarometer');
    if (res == null) {
      return BarometerReading(available: false, timestamp: DateTime.now());
    }
    return BarometerReading.fromMap(res);
  }

  @override
  Future<void> startTrackingSession() async {
    if (!_isSupportedMobilePlatform) return;
    await _channel.invokeMethod<void>('startTrackingSession');
  }

  @override
  Future<void> stopTrackingSession() async {
    if (!_isSupportedMobilePlatform) return;
    await _channel.invokeMethod<void>('stopTrackingSession');
  }

  @override
  Future<({GpsReading? gps, BarometerReading? barometer})>
      readLatestSample() async {
    if (!_isSupportedMobilePlatform) {
      return (gps: null, barometer: null);
    }
    final res =
        await _channel.invokeMapMethod<Object?, Object?>('readLatestSample');
    if (res == null) return (gps: null, barometer: null);

    final rawGps = res['gps'];
    final rawBaro = res['barometer'];
    return (
      gps: rawGps is Map<Object?, Object?> ? GpsReading.fromMap(rawGps) : null,
      barometer: rawBaro is Map<Object?, Object?>
          ? BarometerReading.fromMap(rawBaro)
          : null,
    );
  }

  @override
  Future<String?> getOrCreateAnonymousUserId() async {
    if (!_isSupportedMobilePlatform) return null;
    return _channel.invokeMethod<String>('getOrCreateAnonymousUserId');
  }

  @override
  Future<void> openAppSettings() async {
    if (!_isSupportedMobilePlatform) return;
    await _channel.invokeMethod<void>('openAppSettings');
  }

  @override
  Future<void> openLocationSettings() async {
    if (!_isSupportedMobilePlatform) return;
    await _channel.invokeMethod<void>('openLocationSettings');
  }
}

class SensorService {
  final SensorPlatformBridge _bridge;

  LocationAltitudeSnapshot _state = const LocationAltitudeSnapshot(
    capabilities: SensorCapabilities.unknown,
    userConsentedGps: false,
    userConsentedBarometer: false,
  );

  SensorService({SensorPlatformBridge? bridge})
      : _bridge = bridge ?? MethodChannelSensorBridge();

  LocationAltitudeSnapshot get currentState => _state;

  Future<LocationAltitudeSnapshot> loadCapabilities({
    bool autoSyncConsentFromOs = true,
  }) async {
    final caps = await _bridge.getCapabilities();
    final gpsConsent = autoSyncConsentFromOs &&
            caps.locationPermissionStatus == SensorPermissionStatus.granted
        ? true
        : _state.userConsentedGps;
    final baroConsent = autoSyncConsentFromOs &&
            caps.barometerPresent &&
            caps.barometerPermissionStatus == SensorPermissionStatus.granted &&
            gpsConsent
        ? true
        : _state.userConsentedBarometer;

    _state = _state.copyWith(
      capabilities: caps,
      userConsentedGps: gpsConsent,
      userConsentedBarometer: baroConsent,
    );
    return _state;
  }

  Future<LocationAltitudeSnapshot> requestPermissionsAndRead({
    bool requestGps = true,
    bool requestBarometerIfPresent = true,
  }) async {
    var caps = await _bridge.getCapabilities();
    var gpsConsent = _state.userConsentedGps;
    var baroConsent = _state.userConsentedBarometer;

    if (requestGps) {
      gpsConsent = true;
      final locPerm = await _bridge.requestLocationPermission();
      caps = SensorCapabilities(
        gpsHardwarePresent: caps.gpsHardwarePresent,
        locationServiceEnabled: caps.locationServiceEnabled,
        locationPermissionStatus: locPerm,
        barometerPresent: caps.barometerPresent,
        barometerPermissionStatus: caps.barometerPermissionStatus,
      );
    }

    if (requestBarometerIfPresent) {
      if (caps.barometerPresent) {
        baroConsent = true;
        final baroPerm = await _bridge.requestBarometerPermission();
        caps = SensorCapabilities(
          gpsHardwarePresent: caps.gpsHardwarePresent,
          locationServiceEnabled: caps.locationServiceEnabled,
          locationPermissionStatus: caps.locationPermissionStatus,
          barometerPresent: caps.barometerPresent,
          barometerPermissionStatus: baroPerm,
        );
      } else {
        baroConsent = false;
      }
    }

    _state = _state.copyWith(
      capabilities: caps,
      userConsentedGps: gpsConsent,
      userConsentedBarometer: baroConsent,
      clearGpsError: true,
      clearBarometerError: true,
    );

    return refreshReadings();
  }

  Future<LocationAltitudeSnapshot> refreshReadings() =>
      sampleSensors(readGps: true, readBarometer: true);

  Future<LocationAltitudeSnapshot> sampleSensors({
    bool readGps = true,
    bool readBarometer = true,
  }) async {
    final caps = await _bridge.getCapabilities();
    GpsReading? gps = _state.gps;
    BarometerReading? barometer = _state.barometer;
    String? gpsError = readGps ? null : _state.gpsError;
    String? barometerError = readBarometer ? null : _state.barometerError;

    if (readGps &&
        _state.userConsentedGps &&
        caps.locationPermissionStatus == SensorPermissionStatus.granted) {
      if (!caps.locationServiceEnabled) {
        gpsError = 'Location services (GPS) are turned off on your phone.';
      } else {
        try {
          gps = await _bridge.readGpsAndAltitude();
        } on PlatformException catch (e) {
          gpsError = e.message ?? 'Could not read GPS location.';
        } catch (e) {
          gpsError = e.toString();
        }
      }
    }

    if (caps.barometerPresent) {
      if (readBarometer &&
          _state.userConsentedBarometer &&
          caps.barometerPermissionStatus == SensorPermissionStatus.granted) {
        try {
          barometer = await _bridge.readBarometer();
        } on PlatformException catch (e) {
          barometerError = e.message ?? 'Could not read barometer sensor.';
        } catch (e) {
          barometerError = e.toString();
        }
      }
    } else {
      barometer = BarometerReading(available: false, timestamp: DateTime.now());
    }

    _state = LocationAltitudeSnapshot(
      capabilities: caps,
      userConsentedGps: _state.userConsentedGps,
      userConsentedBarometer: _state.userConsentedBarometer,
      gps: gps,
      barometer: barometer,
      gpsError: gpsError,
      barometerError: barometerError,
    );
    return _state;
  }

  Future<void> startTrackingSession() => _bridge.startTrackingSession();
  Future<void> stopTrackingSession() => _bridge.stopTrackingSession();
  Future<String?> getOrCreateAnonymousUserId() =>
      _bridge.getOrCreateAnonymousUserId();

  Future<LocationAltitudeSnapshot> readTrackingTick() async {
    if (!_state.userConsentedGps) return _state;
    final sample = await _bridge.readLatestSample();
    final nextGps = sample.gps ?? _state.gps;
    final nextBaro = (_state.capabilities.barometerPresent &&
            _state.userConsentedBarometer &&
            sample.barometer != null &&
            sample.barometer!.pressureHpa != null)
        ? sample.barometer
        : _state.barometer;

    _state = _state.copyWith(
      gps: nextGps,
      barometer: nextBaro,
      clearGpsError: sample.gps != null,
      clearBarometerError: sample.barometer != null,
    );
    return _state;
  }

  void revokeInAppAccess() {
    _bridge.stopTrackingSession();
    _state = LocationAltitudeSnapshot(
      capabilities: _state.capabilities,
      userConsentedGps: false,
      userConsentedBarometer: false,
    );
  }

  Future<void> openAppSettings() => _bridge.openAppSettings();
  Future<void> openLocationSettings() => _bridge.openLocationSettings();
}
