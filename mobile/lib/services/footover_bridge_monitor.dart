import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'sensor_service.dart';

enum AltitudeTrackingSource { barometer, gps }

class FootoverBridgeState {
  final bool isRunning;
  final bool hasCompleted;
  final Duration totalDuration;
  final Duration remaining;
  final AltitudeTrackingSource? source;
  final double? baselineAltitudeMeters;
  final double? currentAltitudeMeters;
  final double? relativeChangeMeters;
  final double peakChangeMeters;
  final bool isOnFootoverBridge;
  final String? errorMessage;

  const FootoverBridgeState({
    this.isRunning = false,
    this.hasCompleted = false,
    this.totalDuration = const Duration(minutes: 3),
    this.remaining = const Duration(minutes: 3),
    this.source,
    this.baselineAltitudeMeters,
    this.currentAltitudeMeters,
    this.relativeChangeMeters,
    this.peakChangeMeters = 0,
    this.isOnFootoverBridge = false,
    this.errorMessage,
  });

  String get sourceLabel {
    switch (source) {
      case AltitudeTrackingSource.barometer:
        return 'Barometer';
      case AltitudeTrackingSource.gps:
        return 'GPS altitude';
      case null:
        return '—';
    }
  }

  FootoverBridgeState copyWith({
    bool? isRunning,
    bool? hasCompleted,
    Duration? totalDuration,
    Duration? remaining,
    AltitudeTrackingSource? source,
    double? baselineAltitudeMeters,
    double? currentAltitudeMeters,
    double? relativeChangeMeters,
    double? peakChangeMeters,
    bool? isOnFootoverBridge,
    String? errorMessage,
    bool clearError = false,
  }) {
    return FootoverBridgeState(
      isRunning: isRunning ?? this.isRunning,
      hasCompleted: hasCompleted ?? this.hasCompleted,
      totalDuration: totalDuration ?? this.totalDuration,
      remaining: remaining ?? this.remaining,
      source: source ?? this.source,
      baselineAltitudeMeters:
          baselineAltitudeMeters ?? this.baselineAltitudeMeters,
      currentAltitudeMeters:
          currentAltitudeMeters ?? this.currentAltitudeMeters,
      relativeChangeMeters: relativeChangeMeters ?? this.relativeChangeMeters,
      peakChangeMeters: peakChangeMeters ?? this.peakChangeMeters,
      isOnFootoverBridge: isOnFootoverBridge ?? this.isOnFootoverBridge,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class FootoverBridgeMonitor extends ChangeNotifier {
  static const Duration defaultDuration = Duration(minutes: 3);
  static const double targetClimbMeters = 10.0;

  final SensorService _sensorService;
  final Duration duration;
  final Duration tickInterval;
  final Duration sampleInterval;
  final void Function(LocationAltitudeSnapshot snapshot)? onSnapshotUpdated;
  final VoidCallback? onBridgeDetected;

  FootoverBridgeState _state;
  Timer? _countdownTimer;
  Timer? _sampleTimer;
  bool _samplingInFlight = false;
  bool _disposed = false;

  FootoverBridgeMonitor({
    required SensorService sensorService,
    this.duration = defaultDuration,
    this.tickInterval = const Duration(seconds: 1),
    this.sampleInterval = const Duration(seconds: 2),
    this.onSnapshotUpdated,
    this.onBridgeDetected,
  })  : _sensorService = sensorService,
        _state = FootoverBridgeState(
          totalDuration: duration,
          remaining: duration,
        );

  FootoverBridgeState get state => _state;

  Future<void> start() async {
    _cancelTimers();
    _state = FootoverBridgeState(
      isRunning: true,
      hasCompleted: false,
      totalDuration: duration,
      remaining: duration,
      peakChangeMeters: 0,
      isOnFootoverBridge: false,
    );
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

    if (_disposed || !_state.isRunning) return;

    final picked = _pickAltitudeSource(snap);
    if (picked == null) {
      _state = _state.copyWith(
        isRunning: false,
        hasCompleted: false,
        errorMessage: snap.gpsError ??
            snap.barometerError ??
            'Could not read baseline altitude. Grant GPS/barometer permission and retry.',
      );
      _notify();
      return;
    }

    _state = _state.copyWith(
      source: picked.source,
      baselineAltitudeMeters: picked.altitudeMeters,
      currentAltitudeMeters: picked.altitudeMeters,
      relativeChangeMeters: 0.0,
      peakChangeMeters: 0.0,
      clearError: true,
    );
    _notify();

    _countdownTimer = Timer.periodic(tickInterval, (_) {
      if (_disposed || !_state.isRunning) return;
      final nextRemaining = _state.remaining - tickInterval;
      if (nextRemaining <= Duration.zero) {
        _cancelTimers();
        _state = _state.copyWith(
          isRunning: false,
          hasCompleted: true,
          remaining: Duration.zero,
        );
        _notify();
      } else {
        _state = _state.copyWith(remaining: nextRemaining);
        _notify();
      }
    });

    _sampleTimer = Timer.periodic(sampleInterval, (_) {
      sampleNow();
    });
  }

  Future<void> sampleNow() async {
    if (_disposed || !_state.isRunning || _samplingInFlight) return;
    final source = _state.source;
    final baseline = _state.baselineAltitudeMeters;
    if (source == null || baseline == null) return;

    _samplingInFlight = true;
    try {
      final snap = await _sensorService.sampleSensors(
        readGps: source == AltitudeTrackingSource.gps,
        readBarometer: source == AltitudeTrackingSource.barometer,
      );
      onSnapshotUpdated?.call(snap);
      if (_disposed || !_state.isRunning) return;

      final alt = source == AltitudeTrackingSource.barometer
          ? snap.barometer?.altitudeMeters
          : snap.gps?.altitudeMeters;
      if (alt == null) return;

      final delta = alt - baseline;
      final peak = math.max(_state.peakChangeMeters, delta);
      final reachedBridge =
          _state.isOnFootoverBridge || delta >= targetClimbMeters;
      final newlyDetected = !_state.isOnFootoverBridge && reachedBridge;

      _state = _state.copyWith(
        currentAltitudeMeters: alt,
        relativeChangeMeters: delta,
        peakChangeMeters: peak,
        isOnFootoverBridge: reachedBridge,
        clearError: true,
      );
      _notify();

      if (newlyDetected) {
        onBridgeDetected?.call();
      }
    } finally {
      _samplingInFlight = false;
    }
  }

  void stop() {
    _cancelTimers();
    if (_state.isRunning) {
      _state = _state.copyWith(isRunning: false);
      _notify();
    }
  }

  ({AltitudeTrackingSource source, double altitudeMeters})? _pickAltitudeSource(
    LocationAltitudeSnapshot snap,
  ) {
    final baroAlt = snap.barometer?.available == true
        ? snap.barometer?.altitudeMeters
        : null;
    if (baroAlt != null) {
      return (source: AltitudeTrackingSource.barometer, altitudeMeters: baroAlt);
    }
    final gpsAlt = snap.gps?.altitudeMeters;
    if (gpsAlt != null) {
      return (source: AltitudeTrackingSource.gps, altitudeMeters: gpsAlt);
    }
    return null;
  }

  void _cancelTimers() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _sampleTimer?.cancel();
    _sampleTimer = null;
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
    super.dispose();
  }
}
