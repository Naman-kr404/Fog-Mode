import 'package:flutter/material.dart';

import '../models/fogmode_models.dart';
import 'connection_overview_card.dart';

class StatusAndSettingsCard extends StatefulWidget {
  final Journey journey;
  final TrainStatusUpdate? latestUpdate;
  final double stalenessMinutes;
  final bool isRefreshingNTES;
  final String? refreshError;
  final bool isSavingStatus;
  final bool isSavingPrefs;
  final VoidCallback onRefreshNTES;
  final void Function(Map<String, dynamic> input) onSubmitStatus;
  final void Function(PassengerPreferences prefs) onUpdatePreferences;

  const StatusAndSettingsCard({
    super.key,
    required this.journey,
    required this.latestUpdate,
    required this.stalenessMinutes,
    required this.isRefreshingNTES,
    required this.refreshError,
    required this.isSavingStatus,
    required this.isSavingPrefs,
    required this.onRefreshNTES,
    required this.onSubmitStatus,
    required this.onUpdatePreferences,
  });

  @override
  State<StatusAndSettingsCard> createState() => _StatusAndSettingsCardState();
}

class _StatusAndSettingsCardState extends State<StatusAndSettingsCard> {
  final _delayController = TextEditingController();
  final _plat1Controller = TextEditingController();
  final _plat2Controller = TextEditingController();
  final _staleController = TextEditingController();
  final _bufferController = TextEditingController();

  double _trend = 0;
  bool _updateAvailable = true;
  String _walkingSpeed = 'normal';
  bool _heavyLuggage = false;
  bool _accessibility = false;

  @override
  void initState() {
    super.initState();
    _syncFromProps();
  }

  @override
  void didUpdateWidget(covariant StatusAndSettingsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.journey.id != widget.journey.id ||
        oldWidget.latestUpdate?.updatedAt != widget.latestUpdate?.updatedAt ||
        oldWidget.journey.preferences.walkingSpeed !=
            widget.journey.preferences.walkingSpeed) {
      _syncFromProps();
    }
  }

  void _syncFromProps() {
    final legs = widget.journey.legs;
    _delayController.text = '${widget.latestUpdate?.delayMinutes ?? 0}';
    _plat1Controller.text = legs.isNotEmpty ? legs[0].platform : '';
    _plat2Controller.text = legs.length > 1 ? legs[1].platform : '';
    _staleController.text = '${widget.stalenessMinutes.round()}';
    _trend = widget.latestUpdate?.delayTrendMinPerHr ?? 0;
    _updateAvailable = widget.latestUpdate?.updateAvailable ?? true;

    _walkingSpeed = widget.journey.preferences.walkingSpeed;
    _heavyLuggage = widget.journey.preferences.hasHeavyLuggage;
    _accessibility = widget.journey.preferences.needsAccessibility;
    _bufferController.text =
        '${widget.journey.preferences.safetyBufferMinutes}';
  }

  @override
  void dispose() {
    _delayController.dispose();
    _plat1Controller.dispose();
    _plat2Controller.dispose();
    _staleController.dispose();
    _bufferController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final leg1 = widget.journey.legs.isNotEmpty ? widget.journey.legs[0] : null;
    final currentDelay = widget.latestUpdate?.delayMinutes ?? 0;
    final isLiveNTES = widget.latestUpdate?.source == 'ntes_live';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Card 1: Live NTES Status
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
                    'Live NTES status · #${leg1?.trainNumber ?? ''}',
                    style: const TextStyle(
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
                      isLiveNTES ? 'NTES live' : 'Manual',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                widget.latestUpdate?.currentLocation ??
                    'No live status fetched yet.',
                style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'At ${leg1?.destinationCode ?? ''}: ${currentDelay > 0 ? '+${currentDelay}m late' : currentDelay < 0 ? '${currentDelay}m early' : 'On time'}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  if (widget.latestUpdate != null)
                    Text(
                      'Fetched ${formatClock(widget.latestUpdate!.updatedAt)}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed:
                      widget.isRefreshingNTES ? null : widget.onRefreshNTES,
                  child: Text(
                    widget.isRefreshingNTES
                        ? 'Fetching NTES...'
                        : 'Refresh live NTES status',
                  ),
                ),
              ),
              if (widget.refreshError != null) ...[
                const SizedBox(height: 8),
                Text(
                  widget.refreshError!,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Card 2: Manual Delay Override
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
              const Text(
                'Manual delay / what-if check',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 88,
                    child: TextField(
                      controller: _delayController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Delay (m)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [0, 10, 15, 20, 30]
                          .map(
                            (v) => OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                minimumSize: Size.zero,
                              ),
                              onPressed: () => setState(
                                () => _delayController.text = '$v',
                              ),
                              child: Text(v == 0 ? '0m' : '+${v}m'),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _plat1Controller,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Arrival PF',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _plat2Controller,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Departure PF',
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
                    child: TextField(
                      controller: _staleController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Update age (m)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<double>(
                      value: _trend,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Trend',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('Steady')),
                        DropdownMenuItem(value: 15, child: Text('Worsening')),
                        DropdownMenuItem(value: -10, child: Text('Recovering')),
                      ],
                      onChanged: (v) => setState(() => _trend = v ?? 0),
                    ),
                  ),
                ],
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text(
                  'Live updates unavailable (widens uncertainty)',
                  style: TextStyle(fontSize: 12),
                ),
                value: !_updateAvailable,
                onChanged: (v) =>
                    setState(() => _updateAvailable = !(v ?? false)),
              ),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: widget.isSavingStatus
                      ? null
                      : () {
                          widget.onSubmitStatus({
                            'delay_minutes':
                                int.tryParse(_delayController.text) ?? 0,
                            'delay_trend_min_per_hr': _trend,
                            'observed_platform': _plat1Controller.text.trim(),
                            'second_train_platform':
                                _plat2Controller.text.trim(),
                            'update_available': _updateAvailable,
                            'last_updated_minutes_ago':
                                int.tryParse(_staleController.text) ?? 0,
                            'source': 'passenger_input',
                          });
                        },
                  child: Text(
                    widget.isSavingStatus
                        ? 'Recalculating...'
                        : 'Apply manual delay',
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Card 3: Transfer Preferences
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
              const Text(
                'Transfer & walking assumptions',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<String>(
                      value: _walkingSpeed,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Walking speed',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'fast', child: Text('Fast (0.8x)')),
                        DropdownMenuItem(
                            value: 'normal', child: Text('Normal (1.0x)')),
                        DropdownMenuItem(
                            value: 'luggage', child: Text('Luggage (1.3x)')),
                        DropdownMenuItem(
                            value: 'assisted', child: Text('Assisted (1.6x)')),
                      ],
                      onChanged: (v) =>
                          setState(() => _walkingSpeed = v ?? 'normal'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _bufferController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Buffer (m)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Heavy luggage (+2m)',
                    style: TextStyle(fontSize: 12)),
                value: _heavyLuggage,
                onChanged: (v) => setState(() => _heavyLuggage = v ?? false),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Step-free / lift access (+3m)',
                    style: TextStyle(fontSize: 12)),
                value: _accessibility,
                onChanged: (v) => setState(() => _accessibility = v ?? false),
              ),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: widget.isSavingPrefs
                      ? null
                      : () {
                          widget.onUpdatePreferences(
                            PassengerPreferences(
                              walkingSpeed: _walkingSpeed,
                              hasHeavyLuggage: _heavyLuggage,
                              needsAccessibility: _accessibility,
                              safetyBufferMinutes:
                                  int.tryParse(_bufferController.text) ?? 5,
                            ),
                          );
                        },
                  child: Text(
                    widget.isSavingPrefs ? 'Saving...' : 'Apply transfer settings',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
