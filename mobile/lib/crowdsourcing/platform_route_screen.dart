import 'package:flutter/material.dart';

import '../models/fogmode_models.dart';
import '../screens/platform_map_editor_screen.dart';
import '../services/api_client.dart';
import '../services/sensor_service.dart';
import '../services/station_telemetry_collector.dart';
import 'crowdsourcing_models.dart';
import 'navigation_api_service.dart';

class PlatformRouteScreen extends StatefulWidget {
  final FogModeApiClient api;
  final SensorService sensorService;
  final NavigationApiService? navigationService;
  final List<Station> initialStations;
  final String initialStationCode;
  final String initialTargetPlatform;
  final String initialFromPlatform;

  const PlatformRouteScreen({
    super.key,
    required this.api,
    required this.sensorService,
    this.navigationService,
    this.initialStations = const <Station>[],
    this.initialStationCode = 'JTJ',
    this.initialTargetPlatform = '5',
    this.initialFromPlatform = '',
  });

  @override
  State<PlatformRouteScreen> createState() => _PlatformRouteScreenState();
}

class _PlatformRouteScreenState extends State<PlatformRouteScreen> {
  late final NavigationApiService _navApi;
  final TextEditingController _stationController = TextEditingController();
  final TextEditingController _targetPlatformController =
      TextEditingController();
  final TextEditingController _fromPlatformController = TextEditingController();

  List<Station> _stations = <Station>[];
  StationNavigationLayout? _layout;
  StationLayout? _crowdsourcedMap;
  bool _loading = false;
  bool _detectingGps = false;
  String? _error;
  String? _nearestNote;

  @override
  void initState() {
    super.initState();
    _navApi = widget.navigationService ?? NavigationApiService(api: widget.api);
    _stations = widget.initialStations;
    _stationController.text = widget.initialStationCode.toUpperCase();
    _targetPlatformController.text = widget.initialTargetPlatform;
    _fromPlatformController.text = widget.initialFromPlatform;
    _loadStationsIfNeeded();
    _fetchRoute();
  }

  @override
  void dispose() {
    _stationController.dispose();
    _targetPlatformController.dispose();
    _fromPlatformController.dispose();
    super.dispose();
  }

  Future<void> _loadStationsIfNeeded() async {
    if (_stations.isNotEmpty) return;
    try {
      final loaded = await widget.api.listStations();
      if (!mounted) return;
      setState(() => _stations = loaded);
    } catch (_) {}
  }

  Future<void> _detectNearestStation() async {
    setState(() {
      _detectingGps = true;
      _nearestNote = null;
    });
    try {
      var snap = await widget.sensorService.loadCapabilities();
      if (!snap.userConsentedGps ||
          snap.capabilities.locationPermissionStatus !=
              SensorPermissionStatus.granted) {
        snap = await widget.sensorService.requestPermissionsAndRead(
          requestGps: true,
          requestBarometerIfPresent: false,
        );
      } else {
        snap = await widget.sensorService.sampleSensors(
          readGps: true,
          readBarometer: false,
        );
      }

      if (!mounted) return;
      final gps = snap.gps;
      if (gps == null || _stations.isEmpty) {
        setState(() {
          _detectingGps = false;
          _nearestNote = snap.gpsError ?? 'Could not determine GPS location.';
        });
        return;
      }

      Station? best;
      double bestDist = double.infinity;
      for (final st in _stations) {
        if (st.latitude == 0 && st.longitude == 0) continue;
        final d = haversineDistanceMeters(
          gps.latitude,
          gps.longitude,
          st.latitude,
          st.longitude,
        );
        if (d < bestDist) {
          bestDist = d;
          best = st;
        }
      }

      if (best != null) {
        _stationController.text = best.code;
        _nearestNote = bestDist < 1000
            ? 'Nearest: ${best.name} (${bestDist.round()} m)'
            : 'Nearest: ${best.name} (${(bestDist / 1000).toStringAsFixed(1)} km)';
        setState(() => _detectingGps = false);
        await _fetchRoute();
      } else {
        setState(() {
          _detectingGps = false;
          _nearestNote = 'No station coordinates available.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detectingGps = false;
        _nearestNote = e.toString();
      });
    }
  }

  Future<void> _fetchRoute() async {
    final code = _stationController.text.trim().toUpperCase();
    if (code.isEmpty) return;

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _navApi.getNavigationLayout(
          code,
          targetPlatform: _targetPlatformController.text.trim(),
          fromPlatform: _fromPlatformController.text.trim(),
        ),
        _navApi.getCombinedMap(code).then((combined) async =>
            combined ?? await _navApi.getCrowdsourcedMap(code)),
      ]);
      if (!mounted) return;
      setState(() {
        _layout = results[0] as StationNavigationLayout?;
        _crowdsourcedMap = results[1] as StationLayout?;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final layout = _layout;
    final targetPf = _targetPlatformController.text.trim();
    final fromPf = _fromPlatformController.text.trim();
    final steps = layout?.resolveSteps(targetPf, fromPlatform: fromPf) ??
        const <NavigationRouteStep>[];

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Platform Route Guide',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Crowdsourced station navigation',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Uses multi-user GPS + barometer traces from station_layouts to guide you via entrances, footover bridges, subways, and boarding zones.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 12),
                if (_stations.isNotEmpty) ...[
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: _stations.map((s) {
                        final selected = s.code.toUpperCase() ==
                            _stationController.text.trim().toUpperCase();
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(s.code),
                            selected: selected,
                            onSelected: (_) {
                              _stationController.text = s.code;
                              _fetchRoute();
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _stationController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'Station code',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _fromPlatformController,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'From PF (opt)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _targetPlatformController,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'To PF',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _detectingGps ? null : _detectNearestStation,
                        icon: const Icon(Icons.my_location, size: 16),
                        label: Text(
                          _detectingGps ? 'Locating...' : 'Nearest station',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _loading ? null : _fetchRoute,
                        icon: const Icon(Icons.alt_route, size: 16),
                        label: const Text('Find route'),
                      ),
                    ),
                  ],
                ),
                if (_nearestNote != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _nearestNote!,
                    style:
                        const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 12),

          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
              ),
            )
          else if (layout == null && _crowdsourcedMap == null) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'No crowdsourced route map for ${_stationController.text.trim().toUpperCase()} yet',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Once at least 3 independent travellers log station geofence telemetry and the Python pipeline builds station_layouts, step-by-step platform navigation will appear here.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
          ] else ...[
            if (layout != null)
              Container(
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
                        Text(
                          '${layout.stationId} → Platform ${targetPf.isEmpty ? '?' : targetPf}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '${layout.userCount} users · v${layout.version}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF065F46),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${layout.nodes.length} mapped nodes · ${layout.platforms.length} platform(s) indexed (${layout.traceCount} traces)',
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    if (layout.platforms.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: layout.platforms.keys.map((pf) {
                          return ActionChip(
                            label: Text('Platform $pf'),
                            onPressed: () {
                              _targetPlatformController.text = pf;
                              _fetchRoute();
                            },
                          );
                        }).toList(),
                      ),
                    ],
                    const SizedBox(height: 12),
                    const Divider(height: 1, color: Color(0xFFE2E8F0)),
                    const SizedBox(height: 12),
                    if (steps.isEmpty)
                      Text(
                        'Platform $targetPf has not been mapped in this station graph yet.',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF475569)),
                      )
                    else
                      ...List.generate(steps.length, (i) {
                        final st = steps[i];
                        return _RouteStepTile(
                          index: i + 1,
                          step: st,
                          isLast: i == steps.length - 1,
                        );
                      }),
                  ],
                ),
              ),
            if (_crowdsourcedMap != null) ...[
              const SizedBox(height: 12),
              _CrowdsourcedMapVisualCard(
                map: _crowdsourcedMap!,
                targetPlatform: targetPf,
                fromPlatform: fromPf,
                onUpdatePlacement: () async {
                  final saved = await Navigator.of(context).push<StationLayout>(
                    MaterialPageRoute(
                      builder: (_) => PlatformMapEditorScreen(
                        api: widget.api,
                        initialStationCode: _crowdsourcedMap!.stationCode,
                        initialStationName: _crowdsourcedMap!.stationName,
                      ),
                    ),
                  );
                  if (saved != null && mounted) {
                    _fetchRoute();
                  }
                },
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _RouteStepTile extends StatelessWidget {
  final int index;
  final NavigationRouteStep step;
  final bool isLast;

  const _RouteStepTile({
    required this.index,
    required this.step,
    required this.isLast,
  });

  IconData _iconForType(String type) {
    switch (type) {
      case 'entrance':
        return Icons.door_front_door_outlined;
      case 'bridge':
        return Icons.stairs_outlined;
      case 'subway':
        return Icons.subway_outlined;
      case 'boarding_zone':
        return Icons.train_outlined;
      default:
        return Icons.directions_walk;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: const BoxDecoration(
              color: Color(0xFFF1F5F9),
              shape: BoxShape.circle,
            ),
            child: Icon(_iconForType(step.type),
                size: 16, color: const Color(0xFF0F172A)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$index. ${step.instruction}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (step.distanceM > 0) '${step.distanceM.round()} m',
                    if (step.levelChangeM != 0)
                      '${step.levelChangeM > 0 ? '+' : ''}${step.levelChangeM.toStringAsFixed(1)} m level',
                    if (step.confidence > 0)
                      '${(step.confidence * 100).round()}% confidence (${step.userCount} users)',
                  ].join(' · '),
                  style:
                      const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CrowdsourcedMapVisualCard extends StatelessWidget {
  final StationLayout map;
  final String targetPlatform;
  final String fromPlatform;
  final VoidCallback? onUpdatePlacement;

  const _CrowdsourcedMapVisualCard({
    required this.map,
    required this.targetPlatform,
    required this.fromPlatform,
    this.onUpdatePlacement,
  });

  @override
  Widget build(BuildContext context) {
    final platformBlocks =
        map.blocks.where((b) => b.kind == 'platform').toList();
    final crossingBlocks = map.blocks
        .where((b) => b.kind == 'footbridge' || b.kind == 'underpass')
        .toList();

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
              const Text(
                'Crowdsourced GPS map',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F172A),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'crowdsourced_map · v${map.sourceVersion > 0 ? map.sourceVersion : 1}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Platform centers and footover-bridge platform waypoints derived from station_layouts.',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final scale = width / map.canvasWidth;
              final height = map.canvasHeight * scale;

              return Container(
                width: width,
                height: height,
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Draw rectangular platforms first, then footover bridges + waypoints on top
                    ...map.blocks
                        .where((b) =>
                            b.kind != 'footbridge' && b.kind != 'underpass')
                        .map((b) => _buildBlockWidget(b, scale)),
                    ...crossingBlocks.map((b) => _buildBlockWidget(b, scale)),
                    for (final cr in crossingBlocks)
                      for (final wp in cr.coordinates)
                        Positioned(
                          left: wp.x * scale - 4,
                          top: wp.y * scale - 4,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: const Color(0xFFB45309),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.5),
                            ),
                          ),
                        ),
                  ],
                ),
              );
            },
          ),
          if (platformBlocks.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              'Platform center coordinates',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            ...platformBlocks.map((b) {
              final coordText = (b.lat != null && b.lon != null)
                  ? '(${b.lat!.toStringAsFixed(5)}, ${b.lon!.toStringAsFixed(5)})'
                  : '—';
              return Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  'PF ${b.platformNumber} center: $coordText · ${b.width}x${b.height} box',
                  style:
                      const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                ),
              );
            }),
          ],
          for (final fob in crossingBlocks)
            if (fob.coordinates.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '${fob.label.isNotEmpty ? fob.label : 'Foot Overbridge'} joining coordinates (${fob.coordinates.length} platforms)',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 4),
              ...fob.coordinates.map(
                (wp) => Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    'PF ${wp.platformNumber} junction: (${wp.lat.toStringAsFixed(5)}, ${wp.lon.toStringAsFixed(5)})',
                    style:
                        const TextStyle(fontSize: 11, color: Color(0xFF92400E)),
                  ),
                ),
              ),
            ],
          if (map.unverifiedCount > 0 && onUpdatePlacement != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onUpdatePlacement,
                icon: const Icon(Icons.edit_location_alt_outlined, size: 16),
                label: Text(
                  'Update unverified placement (${map.unverifiedCount})',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBlockWidget(PlatformBlock b, double scale) {
    final isTarget = b.kind == 'platform' && b.platformNumber == targetPlatform;
    final isFrom = b.kind == 'platform' &&
        fromPlatform.isNotEmpty &&
        b.platformNumber == fromPlatform;
    final isBridge = b.kind == 'footbridge' || b.kind == 'underpass';

    Color bg = Colors.white;
    Color border = const Color(0xFF94A3B8);
    Color text = const Color(0xFF0F172A);

    if (b.isVerifiedMatch) {
      bg = const Color(0xFFECFDF5);
      border = const Color(0xFF059669);
      text = const Color(0xFF064E3B);
    } else if (b.isUnverified) {
      bg = const Color(0xFFFEF2F2);
      border = const Color(0xFFDC2626);
      text = const Color(0xFF991B1B);
    } else if (isTarget) {
      bg = const Color(0xFFECFDF5);
      border = const Color(0xFF059669);
    } else if (isFrom) {
      bg = const Color(0xFFEFF6FF);
      border = const Color(0xFF2563EB);
    } else if (isBridge) {
      bg = const Color(0xFFFEF3C7).withValues(alpha: 0.78);
      border = const Color(0xFFD97706);
      text = const Color(0xFF92400E);
    }

    final displayLabel = b.kind == 'platform'
        ? 'PF ${b.platformNumber}${b.lat != null && b.lon != null ? ' (${b.lat!.toStringAsFixed(3)}, ${b.lon!.toStringAsFixed(3)})' : ''}'
        : (b.label.isNotEmpty ? b.label : b.platformNumber);

    return Positioned(
      left: b.x * scale,
      top: b.y * scale,
      width: b.width * scale,
      height: b.height * scale,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: border, width: isBridge ? 1.5 : 1.2),
        ),
        child: Text(
          displayLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: (9 * scale).clamp(8.0, 11.0),
            fontWeight: FontWeight.w600,
            color: text,
          ),
        ),
      ),
    );
  }
}
