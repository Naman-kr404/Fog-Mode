import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/fogmode_models.dart';
import 'api_client.dart';
import 'sensor_service.dart';

double haversineDistanceMeters(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  const earthRadiusMeters = 6371000.0;
  final dLat = _degToRad(lat2 - lat1);
  final dLon = _degToRad(lon2 - lon1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_degToRad(lat1)) *
          math.cos(_degToRad(lat2)) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusMeters * c;
}

double _degToRad(double deg) => deg * math.pi / 180.0;

class BufferedTelemetrySample {
  final DateTime recordedAt;
  final double latitude;
  final double longitude;
  final double? accuracyMeters;
  final double? speedMps;
  final double? gpsAltitudeM;
  final bool barometerPresent;
  final double? pressureHpa;
  final double? baroAltitudeM;

  const BufferedTelemetrySample({
    required this.recordedAt,
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
    this.speedMps,
    this.gpsAltitudeM,
    required this.barometerPresent,
    this.pressureHpa,
    this.baroAltitudeM,
  });

  Map<String, dynamic> toJson() => {
        'recorded_at': recordedAt.toUtc().toIso8601String(),
        'latitude': latitude,
        'longitude': longitude,
        if (accuracyMeters != null) 'accuracy_meters': accuracyMeters,
        if (speedMps != null) 'speed_mps': speedMps,
        if (gpsAltitudeM != null) 'gps_altitude_m': gpsAltitudeM,
        'barometer_present': barometerPresent,
        if (pressureHpa != null) 'pressure_hpa': pressureHpa,
        if (baroAltitudeM != null) 'baro_altitude_m': baroAltitudeM,
      };
}

class TripTelemetryMetadata {
  final String stationCode;
  final String trainNumber;
  final String platformScheduled;
  final String direction; // departing | arriving | transfer

  const TripTelemetryMetadata({
    this.stationCode = '',
    this.trainNumber = '',
    this.platformScheduled = '',
    this.direction = 'transfer',
  });
}

class TelemetryCollectorState {
  final bool isEnabled;
  final bool isCollecting1Hz;
  final bool isInsideGeofence;
  final bool isUploading;
  final Station? nearestStation;
  final double? distanceToStationMeters;
  final double geofenceRadiusMeters;
  final int bufferedCount;
  final int batchTargetCount;
  final int uploadedSamplesCount;
  final int uploadedChunksCount;
  final String? destinationTable;
  final DateTime? lastUploadedAt;
  final String? lastError;

  const TelemetryCollectorState({
    this.isEnabled = false,
    this.isCollecting1Hz = false,
    this.isInsideGeofence = false,
    this.isUploading = false,
    this.nearestStation,
    this.distanceToStationMeters,
    this.geofenceRadiusMeters = StationTelemetryCollector.defaultGeofenceRadiusMeters,
    this.bufferedCount = 0,
    this.batchTargetCount = StationTelemetryCollector.defaultBatchSize,
    this.uploadedSamplesCount = 0,
    this.uploadedChunksCount = 0,
    this.destinationTable,
    this.lastUploadedAt,
    this.lastError,
  });

  TelemetryCollectorState copyWith({
    bool? isEnabled,
    bool? isCollecting1Hz,
    bool? isInsideGeofence,
    bool? isUploading,
    Station? nearestStation,
    double? distanceToStationMeters,
    double? geofenceRadiusMeters,
    int? bufferedCount,
    int? batchTargetCount,
    int? uploadedSamplesCount,
    int? uploadedChunksCount,
    String? destinationTable,
    DateTime? lastUploadedAt,
    String? lastError,
    bool clearError = false,
    bool clearStation = false,
  }) {
    return TelemetryCollectorState(
      isEnabled: isEnabled ?? this.isEnabled,
      isCollecting1Hz: isCollecting1Hz ?? this.isCollecting1Hz,
      isInsideGeofence: isInsideGeofence ?? this.isInsideGeofence,
      isUploading: isUploading ?? this.isUploading,
      nearestStation: clearStation ? null : (nearestStation ?? this.nearestStation),
      distanceToStationMeters: clearStation
          ? null
          : (distanceToStationMeters ?? this.distanceToStationMeters),
      geofenceRadiusMeters: geofenceRadiusMeters ?? this.geofenceRadiusMeters,
      bufferedCount: bufferedCount ?? this.bufferedCount,
      batchTargetCount: batchTargetCount ?? this.batchTargetCount,
      uploadedSamplesCount: uploadedSamplesCount ?? this.uploadedSamplesCount,
      uploadedChunksCount: uploadedChunksCount ?? this.uploadedChunksCount,
      destinationTable: destinationTable ?? this.destinationTable,
      lastUploadedAt: lastUploadedAt ?? this.lastUploadedAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

typedef TelemetryBatchUploader = Future<TelemetryBatchReceipt> Function(
  Map<String, dynamic> payload,
);

/// Collects 1Hz GPS + optional barometer telemetry ONLY while inside a railway station geofence,
/// buffers locally, uploads 30-60s gzip-compressed JSON batches to DynamoDB, and flushes on exit/stop.
class StationTelemetryCollector extends ChangeNotifier {
  static const double defaultGeofenceRadiusMeters = 1500.0;
  static const int defaultBatchSize = 60;
  static const int maxBufferedSamples = 7200; // 2 hours safety cap if offline

  final SensorService _sensorService;
  final TelemetryBatchUploader _uploader;
  final double geofenceRadiusMeters;
  final int batchSize;
  final Duration sampleInterval;
  final Duration geofenceCheckInterval;
  final DateTime Function() _now;
  final void Function(LocationAltitudeSnapshot snapshot)? onSnapshotUpdated;

  final List<BufferedTelemetrySample> _buffer = <BufferedTelemetrySample>[];
  List<Station> _stations = <Station>[];
  String _sessionId;
  String? _anonymousUserId;
  TripTelemetryMetadata _tripMeta = const TripTelemetryMetadata();
  String? _bufferedStationCode;

  Timer? _sampleTimer;
  Timer? _geofenceWatchTimer;
  bool _samplingInFlight = false;
  bool _uploadInFlight = false;
  bool _disposed = false;

  TelemetryCollectorState _state;

  StationTelemetryCollector({
    required SensorService sensorService,
    required FogModeApiClient api,
    TelemetryBatchUploader? uploader,
    this.geofenceRadiusMeters = defaultGeofenceRadiusMeters,
    this.batchSize = defaultBatchSize,
    this.sampleInterval = const Duration(seconds: 1),
    this.geofenceCheckInterval = const Duration(seconds: 30),
    DateTime Function()? clock,
    this.onSnapshotUpdated,
    String? sessionId,
    String? anonymousUserId,
  })  : assert(batchSize >= 1),
        _sensorService = sensorService,
        _uploader = uploader ?? api.uploadTelemetryBatch,
        _now = clock ?? DateTime.now,
        _anonymousUserId = anonymousUserId,
        _sessionId = sessionId ??
            'sess-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(9999)}',
        _state = TelemetryCollectorState(
          geofenceRadiusMeters: geofenceRadiusMeters,
          batchTargetCount: batchSize,
        );

  TelemetryCollectorState get state => _state;
  List<BufferedTelemetrySample> get bufferedSamples =>
      List<BufferedTelemetrySample>.unmodifiable(_buffer);

  void updateStations(List<Station> stations) {
    _stations = stations
        .where((s) => s.latitude != 0.0 || s.longitude != 0.0)
        .toList();
  }

  void updateTripMetadata(TripTelemetryMetadata metadata) {
    _tripMeta = metadata;
  }

  ({Station station, double distanceMeters})? findNearestStation(
    double lat,
    double lon,
  ) {
    if (_stations.isEmpty) return null;
    Station? bestStation;
    double bestDist = double.infinity;

    for (final st in _stations) {
      final d = haversineDistanceMeters(lat, lon, st.latitude, st.longitude);
      if (d < bestDist) {
        bestDist = d;
        bestStation = st;
      }
    }
    if (bestStation == null) return null;
    return (station: bestStation, distanceMeters: bestDist);
  }

  Future<void> start({List<Station>? stations}) async {
    if (stations != null) updateStations(stations);

    _cancelTimers();
    _anonymousUserId ??= await _sensorService.getOrCreateAnonymousUserId() ??
        'anon-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(999999)}';
    _state = _state.copyWith(isEnabled: true, clearError: true);
    _notify();

    LocationAltitudeSnapshot snap = await _sensorService.loadCapabilities();
    if (!snap.userConsentedGps ||
        snap.capabilities.locationPermissionStatus !=
            SensorPermissionStatus.granted) {
      snap = await _sensorService.requestPermissionsAndRead(
        requestGps: true,
        requestBarometerIfPresent: true,
      );
    } else {
      snap = await _sensorService.refreshReadings();
    }
    onSnapshotUpdated?.call(snap);
    if (_disposed || !_state.isEnabled) return;

    if (!snap.userConsentedGps ||
        snap.capabilities.locationPermissionStatus !=
            SensorPermissionStatus.granted) {
      _state = _state.copyWith(
        isEnabled: false,
        lastError: 'Location permission is required to detect station geofences.',
      );
      _notify();
      return;
    }

    await evaluateGeofenceAndSample(initialSnapshot: snap);

    _geofenceWatchTimer = Timer.periodic(geofenceCheckInterval, (_) async {
      if (_disposed || !_state.isEnabled || _state.isCollecting1Hz) return;
      await evaluateGeofenceAndSample();
    });
  }

  Future<void> evaluateGeofenceAndSample({
    LocationAltitudeSnapshot? initialSnapshot,
  }) async {
    if (_disposed || !_state.isEnabled) return;

    final snap =
        initialSnapshot ?? await _sensorService.sampleSensors(readGps: true, readBarometer: false);
    onSnapshotUpdated?.call(snap);

    final gps = snap.gps;
    if (gps == null) {
      _state = _state.copyWith(
        isInsideGeofence: false,
        isCollecting1Hz: false,
        lastError: snap.gpsError ?? 'Waiting for GPS fix to check station geofence.',
      );
      _notify();
      return;
    }

    await _applyGeofenceCheck(gps.latitude, gps.longitude);
  }

  Future<void> _applyGeofenceCheck(double lat, double lon) async {
    final nearest = findNearestStation(lat, lon);
    if (nearest == null) {
      await _exitGeofenceIfNeeded(clearStation: true);
      return;
    }

    final inside = nearest.distanceMeters <= geofenceRadiusMeters;
    if (!inside) {
      _state = _state.copyWith(
        nearestStation: nearest.station,
        distanceToStationMeters: nearest.distanceMeters,
        isInsideGeofence: false,
      );
      await _exitGeofenceIfNeeded(clearStation: false);
      return;
    }

    // If user jumped to a different station geofence, flush previous station buffer first.
    if (_bufferedStationCode != null &&
        _bufferedStationCode != nearest.station.code &&
        _buffer.isNotEmpty) {
      await flushNow();
    }

    _bufferedStationCode = nearest.station.code;
    final entering = !_state.isCollecting1Hz;
    _state = _state.copyWith(
      nearestStation: nearest.station,
      distanceToStationMeters: nearest.distanceMeters,
      isInsideGeofence: true,
      isCollecting1Hz: true,
      clearError: true,
    );
    _notify();

    if (entering) {
      await _sensorService.startTrackingSession();
      _sampleTimer?.cancel();
      _sampleTimer = Timer.periodic(sampleInterval, (_) {
        collectOneSecondTick();
      });
    }
  }

  Future<void> _exitGeofenceIfNeeded({required bool clearStation}) async {
    final wasCollecting = _state.isCollecting1Hz;
    _sampleTimer?.cancel();
    _sampleTimer = null;
    if (wasCollecting) {
      await _sensorService.stopTrackingSession();
    }

    _state = _state.copyWith(
      isInsideGeofence: false,
      isCollecting1Hz: false,
      clearStation: clearStation,
    );
    _notify();

    if (_buffer.isNotEmpty) {
      await flushNow();
    }
  }

  /// Collects one 1-second sample into the local buffer (only while inside a station geofence)
  /// and automatically uploads a compressed batch once [batchSize] (30-60s) samples accumulate.
  Future<void> collectOneSecondTick() async {
    if (_disposed ||
        !_state.isEnabled ||
        !_state.isInsideGeofence ||
        _samplingInFlight) {
      return;
    }

    _samplingInFlight = true;
    try {
      final snap = await _sensorService.readTrackingTick();
      onSnapshotUpdated?.call(snap);
      if (_disposed || !_state.isEnabled) return;

      final gps = snap.gps;
      if (gps == null) return;

      // Re-verify geofence with the live coordinate; flush & stop if user left the station.
      final nearest = findNearestStation(gps.latitude, gps.longitude);
      if (nearest == null || nearest.distanceMeters > geofenceRadiusMeters) {
        if (nearest != null) {
          _state = _state.copyWith(
            nearestStation: nearest.station,
            distanceToStationMeters: nearest.distanceMeters,
          );
        }
        await _exitGeofenceIfNeeded(clearStation: nearest == null);
        return;
      }

      if (_bufferedStationCode != null &&
          _bufferedStationCode != nearest.station.code &&
          _buffer.isNotEmpty) {
        await flushNow();
      }
      _bufferedStationCode = nearest.station.code;

      final baro = snap.barometer;
      final baroPresent =
          snap.capabilities.barometerPresent && (baro?.available ?? false);

      if (_buffer.length >= maxBufferedSamples) {
        _buffer.removeAt(0);
      }
      _buffer.add(
        BufferedTelemetrySample(
          recordedAt: _now().toUtc(),
          latitude: gps.latitude,
          longitude: gps.longitude,
          accuracyMeters: gps.accuracyMeters,
          speedMps: gps.speedMps,
          gpsAltitudeM: gps.altitudeMeters,
          barometerPresent: baroPresent,
          pressureHpa: baroPresent ? baro?.pressureHpa : null,
          baroAltitudeM: baroPresent ? baro?.altitudeMeters : null,
        ),
      );

      _state = _state.copyWith(
        nearestStation: nearest.station,
        distanceToStationMeters: nearest.distanceMeters,
        bufferedCount: _buffer.length,
        clearError: true,
      );
      _notify();

      if (_buffer.length >= batchSize) {
        await flushNow();
      }
    } finally {
      _samplingInFlight = false;
    }
  }

  /// Flushes all locally buffered samples in chunks of up to [batchSize] as gzip-compressed JSON.
  Future<void> flushNow() async {
    if (_uploadInFlight || _buffer.isEmpty) return;
    final stationCode = _bufferedStationCode ?? _state.nearestStation?.code;
    if (stationCode == null || stationCode.isEmpty) return;

    _uploadInFlight = true;
    _state = _state.copyWith(isUploading: true, clearError: true);
    _notify();

    try {
      while (_buffer.isNotEmpty) {
        final takeCount = math.min(batchSize, _buffer.length);
        final chunk = _buffer.sublist(0, takeCount);
        _buffer.removeRange(0, takeCount);

        final matchesTripStation = _tripMeta.stationCode.isEmpty ||
            _tripMeta.stationCode.toUpperCase() == stationCode.toUpperCase();
        final payload = {
          'station_code': stationCode,
          'session_id': _sessionId,
          if (_anonymousUserId != null && _anonymousUserId!.isNotEmpty)
            'anonymous_user_id': _anonymousUserId,
          if (matchesTripStation && _tripMeta.trainNumber.isNotEmpty)
            'train_number': _tripMeta.trainNumber,
          if (matchesTripStation && _tripMeta.platformScheduled.isNotEmpty)
            'platform_scheduled': _tripMeta.platformScheduled,
          if (matchesTripStation && _tripMeta.direction.isNotEmpty)
            'direction': _tripMeta.direction,
          'chunk_start': chunk.first.recordedAt.toUtc().toIso8601String(),
          'chunk_end': chunk.last.recordedAt.toUtc().toIso8601String(),
          'samples': chunk.map((s) => s.toJson()).toList(),
        };

        try {
          final receipt = await _uploader(payload);
          _state = _state.copyWith(
            bufferedCount: _buffer.length,
            uploadedSamplesCount:
                _state.uploadedSamplesCount + receipt.sampleCount,
            uploadedChunksCount: _state.uploadedChunksCount + 1,
            destinationTable: receipt.table,
            lastUploadedAt: _now(),
            clearError: true,
          );
          _notify();
        } catch (e) {
          // Restore chunk at front of local buffer so samples aren't lost on transient network errors.
          _buffer.insertAll(0, chunk);
          if (_buffer.length > maxBufferedSamples) {
            _buffer.removeRange(0, _buffer.length - maxBufferedSamples);
          }
          _state = _state.copyWith(
            bufferedCount: _buffer.length,
            lastError: e.toString(),
          );
          _notify();
          break;
        }
      }
    } finally {
      _uploadInFlight = false;
      _state = _state.copyWith(
        isUploading: false,
        bufferedCount: _buffer.length,
      );
      _notify();
    }
  }

  /// Stops 1Hz collection and immediately flushes any remaining buffered samples.
  Future<void> stopAndFlush() async {
    _cancelTimers();
    await _sensorService.stopTrackingSession();
    _state = _state.copyWith(
      isEnabled: false,
      isCollecting1Hz: false,
    );
    _notify();
    await flushNow();
    if (_buffer.isEmpty) {
      _bufferedStationCode = null;
    }
    _sessionId =
        'sess-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(9999)}';
  }

  void _cancelTimers() {
    _sampleTimer?.cancel();
    _sampleTimer = null;
    _geofenceWatchTimer?.cancel();
    _geofenceWatchTimer = null;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _sensorService.stopTrackingSession();
    super.dispose();
  }
}
