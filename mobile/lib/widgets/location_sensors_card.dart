import 'package:flutter/material.dart';

import '../services/footover_bridge_monitor.dart';
import '../services/sensor_service.dart';
import '../services/station_telemetry_collector.dart';
import 'connection_overview_card.dart';

class LocationSensorsCard extends StatelessWidget {
  final LocationAltitudeSnapshot sensorState;
  final bool isReading;
  final VoidCallback onGrantPermissions;
  final VoidCallback onRefresh;
  final VoidCallback onRevokeInApp;
  final VoidCallback onOpenAppSettings;
  final VoidCallback onOpenLocationSettings;
  final FootoverBridgeState bridgeState;
  final VoidCallback? onStartBridgeTimer;
  final VoidCallback? onStopBridgeTimer;
  final TelemetryCollectorState telemetryState;
  final VoidCallback? onStartTelemetry;
  final VoidCallback? onFlushTelemetry;
  final VoidCallback? onStopAndFlushTelemetry;

  const LocationSensorsCard({
    super.key,
    required this.sensorState,
    required this.isReading,
    required this.onGrantPermissions,
    required this.onRefresh,
    required this.onRevokeInApp,
    required this.onOpenAppSettings,
    required this.onOpenLocationSettings,
    this.bridgeState = const FootoverBridgeState(),
    this.onStartBridgeTimer,
    this.onStopBridgeTimer,
    this.telemetryState = const TelemetryCollectorState(),
    this.onStartTelemetry,
    this.onFlushTelemetry,
    this.onStopAndFlushTelemetry,
  });

  @override
  Widget build(BuildContext context) {
    final caps = sensorState.capabilities;
    final gpsGranted = sensorState.userConsentedGps &&
        caps.locationPermissionStatus == SensorPermissionStatus.granted;
    final gpsDeniedForever =
        caps.locationPermissionStatus == SensorPermissionStatus.deniedForever;
    final baroGranted = caps.barometerPresent &&
        sensorState.userConsentedBarometer &&
        caps.barometerPermissionStatus == SensorPermissionStatus.granted;

    final statusLabel = gpsGranted
        ? (caps.locationServiceEnabled ? 'Active' : 'GPS off')
        : (gpsDeniedForever ? 'Blocked' : 'Permission needed');
    final statusBg = gpsGranted && caps.locationServiceEnabled
        ? const Color(0xFFECFDF5)
        : const Color(0xFFF1F5F9);
    final statusFg = gpsGranted && caps.locationServiceEnabled
        ? const Color(0xFF065F46)
        : const Color(0xFF475569);

    final gps = sensorState.gps;
    final baro = sensorState.barometer;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.my_location_outlined,
                      size: 18, color: Color(0xFF0F172A)),
                  SizedBox(width: 6),
                  Text(
                    'Location & altitude sensors',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: statusFg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Allows Fog Mode to read your GPS location & elevation and barometer pressure (if your phone has one).',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 12),

          // GPS Section
          _SensorTile(
            icon: Icons.gps_fixed,
            title: 'GPS Location & Altitude',
            badge: _permissionBadgeText(
              caps.locationPermissionStatus,
              consented: sensorState.userConsentedGps,
              serviceEnabled: caps.locationServiceEnabled,
            ),
            body: _buildGpsBody(gps, gpsGranted, sensorState.gpsError),
          ),

          const SizedBox(height: 8),

          // Barometer Section (if present)
          _SensorTile(
            icon: Icons.speed_outlined,
            title: 'Barometer (if present)',
            badge: !caps.barometerPresent
                ? 'Not present'
                : _permissionBadgeText(
                    caps.barometerPermissionStatus,
                    consented: sensorState.userConsentedBarometer,
                    serviceEnabled: true,
                  ),
            body: _buildBarometerBody(
              caps,
              baro,
              baroGranted,
              sensorState.barometerError,
            ),
          ),

          const SizedBox(height: 12),

          if (!gpsGranted ||
              (caps.barometerPresent && !sensorState.userConsentedBarometer))
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: isReading ? null : onGrantPermissions,
                icon: const Icon(Icons.verified_user_outlined, size: 16),
                label: Text(
                  isReading
                      ? 'Requesting & reading sensors...'
                      : caps.barometerPresent
                          ? 'Allow GPS & Barometer access'
                          : 'Allow GPS location access',
                ),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: isReading ? null : onRefresh,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text(
                      isReading ? 'Reading...' : 'Refresh location & altitude',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: isReading ? null : onRevokeInApp,
                  child: const Text('Pause'),
                ),
              ],
            ),

          if (gpsDeniedForever ||
              (gpsGranted && !caps.locationServiceEnabled)) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: gpsDeniedForever
                    ? onOpenAppSettings
                    : onOpenLocationSettings,
                icon: const Icon(Icons.settings_outlined, size: 16),
                label: Text(
                  gpsDeniedForever
                      ? 'Open app settings to enable location'
                      : 'Turn on device GPS / Location',
                ),
              ),
            ),
          ],

          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 12),
          _buildFootoverBridgeSection(),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 12),
          _buildTelemetryCrowdsourcingSection(),
        ],
      ),
    );
  }

  Widget _buildTelemetryCrowdsourcingSection() {
    final enabled = telemetryState.isEnabled;
    final inside = telemetryState.isInsideGeofence;
    final nearest = telemetryState.nearestStation;
    final distM = telemetryState.distanceToStationMeters;

    final badgeText = !enabled
        ? 'Off'
        : inside
            ? '1Hz active'
            : 'Outside geofence';
    final badgeBg = enabled && inside
        ? const Color(0xFFECFDF5)
        : const Color(0xFFF1F5F9);
    final badgeFg = enabled && inside
        ? const Color(0xFF065F46)
        : const Color(0xFF475569);

    String geofenceLine;
    if (!enabled) {
      geofenceLine =
          'Paused. Enable to buffer 1s GPS + barometer samples when within ${(telemetryState.geofenceRadiusMeters / 1000).toStringAsFixed(1)} km of a station.';
    } else if (inside && nearest != null) {
      geofenceLine =
          'Inside ${nearest.code} (${nearest.name}) · ${distM?.round() ?? 0} m away';
    } else if (nearest != null && distM != null) {
      geofenceLine =
          'Outside geofence (nearest: ${nearest.code} · ${(distM / 1000).toStringAsFixed(1)} km away) — 1Hz logging paused';
    } else {
      geofenceLine = 'Checking proximity to railway stations...';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Row(
              children: [
                Icon(Icons.cloud_upload_outlined,
                    size: 16, color: Color(0xFF0F172A)),
                SizedBox(width: 6),
                Text(
                  'Station crowdsourcing (60s batch)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                badgeText,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: badgeFg,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                geofenceLine,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Buffered: ${telemetryState.bufferedCount} / ${telemetryState.batchTargetCount}s · Uploaded: ${telemetryState.uploadedSamplesCount} pts (${telemetryState.uploadedChunksCount} gzip batches)',
                style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
              ),
              if (telemetryState.destinationTable != null) ...[
                const SizedBox(height: 2),
                Text(
                  'DynamoDB: ${telemetryState.destinationTable!} · 7-day TTL${telemetryState.lastUploadedAt != null ? ' · Last ${formatClock(telemetryState.lastUploadedAt!)}' : ''}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ],
          ),
        ),
        if (telemetryState.lastError != null) ...[
          const SizedBox(height: 6),
          Text(
            telemetryState.lastError!,
            style: const TextStyle(fontSize: 11, color: Color(0xFFB91C1C)),
          ),
        ],
        const SizedBox(height: 10),
        if (!enabled)
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onStartTelemetry,
              icon: const Icon(Icons.sensors_outlined, size: 16),
              label: const Text('Enable station geofence logging'),
            ),
          )
        else
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: telemetryState.isUploading ||
                          telemetryState.bufferedCount == 0
                      ? null
                      : onFlushTelemetry,
                  icon: const Icon(Icons.upload_outlined, size: 16),
                  label: Text(
                    telemetryState.isUploading
                        ? 'Uploading...'
                        : 'Flush now (${telemetryState.bufferedCount}s)',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: onStopAndFlushTelemetry,
                child: const Text('Stop & flush'),
              ),
            ],
          ),
      ],
    );
  }

  String _formatCountdown(Duration d) {
    final totalSecs = d.inSeconds.clamp(0, 3600);
    final mins = (totalSecs ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSecs % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  String _formatSignedMeters(double meters) {
    final sign = meters >= 0 ? '+' : '';
    return '$sign${meters.toStringAsFixed(1)} m';
  }

  Widget _buildFootoverBridgeSection() {
    final isRunning = bridgeState.isRunning;
    final hasBaseline = bridgeState.baselineAltitudeMeters != null;
    final rel = bridgeState.relativeChangeMeters ?? 0.0;
    final peak = bridgeState.peakChangeMeters;
    final progress =
        (peak / FootoverBridgeMonitor.targetClimbMeters).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Row(
              children: [
                Icon(Icons.stairs_outlined,
                    size: 16, color: Color(0xFF0F172A)),
                SizedBox(width: 6),
                Text(
                  'Footover-bridge detector (3 min)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
            Text(
              isRunning
                  ? _formatCountdown(bridgeState.remaining)
                  : bridgeState.hasCompleted
                      ? '00:00 done'
                      : '03:00',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isRunning
                    ? const Color(0xFF0F172A)
                    : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Tracks relative altitude change for 3 minutes. Reaching +10.0 m detects that you are on the footover-bridge.',
          style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
        ),
        if (bridgeState.isOnFootoverBridge) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFA7F3D0)),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_outline,
                    size: 18, color: Color(0xFF065F46)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'You are on the footover-bridge',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF064E3B),
                        ),
                      ),
                      Text(
                        'Peak altitude gain: ${_formatSignedMeters(peak)} (${bridgeState.sourceLabel})',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF065F46),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (hasBaseline) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Relative change: ${_formatSignedMeters(rel)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      'Peak: ${_formatSignedMeters(peak)} / 10.0 m',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: const Color(0xFFE2E8F0),
                    color: bridgeState.isOnFootoverBridge
                        ? const Color(0xFF059669)
                        : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Baseline: ${bridgeState.baselineAltitudeMeters!.toStringAsFixed(1)} m · Current: ${(bridgeState.currentAltitudeMeters ?? bridgeState.baselineAltitudeMeters!).toStringAsFixed(1)} m (${bridgeState.sourceLabel})',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
        ] else if (bridgeState.hasCompleted && !bridgeState.isOnFootoverBridge) ...[
          const SizedBox(height: 8),
          const Text(
            '3-minute check completed: relative altitude change did not reach 10.0 m.',
            style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
          ),
        ],
        if (bridgeState.errorMessage != null) ...[
          const SizedBox(height: 8),
          Text(
            bridgeState.errorMessage!,
            style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
          ),
        ],
        const SizedBox(height: 10),
        if (isRunning)
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onStopBridgeTimer,
              icon: const Icon(Icons.stop_circle_outlined, size: 16),
              label: Text(
                'Stop 3-min timer (${_formatCountdown(bridgeState.remaining)})',
              ),
            ),
          )
        else
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onStartBridgeTimer,
              icon: const Icon(Icons.timer_outlined, size: 16),
              label: Text(
                bridgeState.hasCompleted
                    ? 'Restart 3-min footover-bridge timer'
                    : 'Start 3-min footover-bridge timer',
              ),
            ),
          ),
      ],
    );
  }

  String _permissionBadgeText(
    SensorPermissionStatus status, {
    required bool consented,
    required bool serviceEnabled,
  }) {
    if (!consented) return 'Not allowed yet';
    switch (status) {
      case SensorPermissionStatus.granted:
        return serviceEnabled ? 'Permitted' : 'GPS off';
      case SensorPermissionStatus.denied:
        return 'Denied';
      case SensorPermissionStatus.deniedForever:
        return 'Denied in settings';
      case SensorPermissionStatus.unavailable:
        return 'Unavailable';
    }
  }

  Widget _buildGpsBody(GpsReading? gps, bool granted, String? error) {
    if (error != null) {
      return Text(
        error,
        style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
      );
    }
    if (!granted) {
      return const Text(
        'Tap Allow below to grant location & GPS altitude permission.',
        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
      );
    }
    if (gps == null) {
      return const Text(
        'Permission granted. Tap Refresh to read current coordinates and altitude.',
        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
      );
    }

    final latLon =
        '${gps.latitude.toStringAsFixed(5)}, ${gps.longitude.toStringAsFixed(5)}';
    final accText = gps.accuracyMeters != null
        ? '±${gps.accuracyMeters!.round()} m'
        : '—';
    final altText = gps.altitudeMeters != null
        ? '${gps.altitudeMeters!.toStringAsFixed(1)} m'
        : 'Unavailable from this provider';
    final vAccText = gps.altitudeAccuracyMeters != null
        ? ' (±${gps.altitudeAccuracyMeters!.round()} m)'
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Coords: $latLon ($accText)',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'GPS altitude: $altText$vAccText · ${gps.provider} · ${formatClock(gps.timestamp)}',
          style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
        ),
      ],
    );
  }

  Widget _buildBarometerBody(
    SensorCapabilities caps,
    BarometerReading? baro,
    bool granted,
    String? error,
  ) {
    if (!caps.barometerPresent) {
      return const Text(
        'No barometer hardware detected on this phone — GPS altitude will be used.',
        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
      );
    }
    if (error != null) {
      return Text(
        error,
        style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
      );
    }
    if (!granted) {
      return const Text(
        'Barometer sensor detected on this device. Tap Allow above to enable pressure & altitude readings.',
        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
      );
    }
    if (baro == null || !baro.available || baro.pressureHpa == null) {
      return const Text(
        'Barometer enabled. Tap Refresh to sample atmospheric pressure & altitude.',
        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
      );
    }

    final pressureText = '${baro.pressureHpa!.toStringAsFixed(1)} hPa';
    final altText = baro.altitudeMeters != null
        ? '~${baro.altitudeMeters!.toStringAsFixed(1)} m'
        : '—';
    final relText = baro.relativeAltitudeMeters != null
        ? ' (Δ ${baro.relativeAltitudeMeters!.toStringAsFixed(1)} m)'
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Pressure: $pressureText · Baro altitude: $altText$relText',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: Color(0xFF0F172A),
          ),
        ),
        if (baro.sensorName != null)
          Text(
            '${baro.sensorName!} · ${formatClock(baro.timestamp)}',
            style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
          ),
      ],
    );
  }
}

class _SensorTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String badge;
  final Widget body;

  const _SensorTile({
    required this.icon,
    required this.title,
    required this.badge,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(icon, size: 15, color: const Color(0xFF334155)),
                  const SizedBox(width: 6),
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
              Text(
                badge,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF475569),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          body,
        ],
      ),
    );
  }
}
