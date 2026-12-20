import 'package:flutter/material.dart';

import '../models/fogmode_models.dart';
import '../services/api_client.dart';

class NewTripScreen extends StatefulWidget {
  final FogModeApiClient api;

  const NewTripScreen({super.key, required this.api});

  @override
  State<NewTripScreen> createState() => _NewTripScreenState();
}

class _NewTripScreenState extends State<NewTripScreen> {
  final _train1NoController = TextEditingController(text: '12608');
  final _train2NoController = TextEditingController(text: '12640');
  final _bufferController = TextEditingController(text: '5');

  DateTime _train1Date = DateTime.now();
  DateTime _train2Date = DateTime.now();

  bool _lookingUp = false;
  bool _creating = false;
  String? _error;
  ConnectionLookupResult? _lookup;

  String _boardingCode = '';
  String _interchange1Code = '';
  String _interchange2Code = '';
  String _destCode = '';
  String _walkingSpeed = 'normal';

  @override
  void dispose() {
    _train1NoController.dispose();
    _train2NoController.dispose();
    _bufferController.dispose();
    super.dispose();
  }

  String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate(bool isFirst) async {
    final initial = isFirst ? _train1Date : _train2Date;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now().subtract(const Duration(days: 7)),
      lastDate: DateTime.now().add(const Duration(days: 120)),
    );
    if (picked == null) return;
    setState(() {
      if (isFirst) {
        _train1Date = picked;
      } else {
        _train2Date = picked;
      }
    });
  }

  Future<void> _fetchTrainDetails() async {
    setState(() {
      _lookingUp = true;
      _error = null;
    });

    try {
      final res = await widget.api.lookupConnection(
        train1Number: _train1NoController.text.trim(),
        train1Date: _fmtDate(_train1Date),
        train2Number: _train2NoController.text.trim(),
        train2Date: _fmtDate(_train2Date),
      );

      final t1 = res.train1.stops;
      final t2 = res.train2.stops;

      setState(() {
        _lookup = res;
        _boardingCode = t1.isNotEmpty ? t1.first.stationCode : '';
        _destCode = t2.isNotEmpty ? t2.last.stationCode : '';
        if (res.suggestedInterchange.isNotEmpty) {
          _interchange1Code = res.suggestedInterchange;
          _interchange2Code = res.suggestedInterchange;
        } else {
          _interchange1Code = t1.isNotEmpty ? t1.last.stationCode : '';
          _interchange2Code = t2.isNotEmpty ? t2.first.stationCode : '';
        }
        _lookingUp = false;
      });
    } catch (e) {
      setState(() {
        _lookup = null;
        _error = e.toString();
        _lookingUp = false;
      });
    }
  }

  NTESStopInfo? _findStop(List<NTESStopInfo> stops, String code) {
    for (final s in stops) {
      if (s.stationCode == code) return s;
    }
    return stops.isNotEmpty ? stops.first : null;
  }

  Future<void> _createTrip() async {
    final lookup = _lookup;
    if (lookup == null) return;

    final boardStop = _findStop(lookup.train1.stops, _boardingCode);
    final arrStop = _findStop(lookup.train1.stops, _interchange1Code) ??
        (lookup.train1.stops.isNotEmpty ? lookup.train1.stops.last : null);
    final depStop = _findStop(lookup.train2.stops, _interchange2Code);
    final endStop = _findStop(lookup.train2.stops, _destCode) ??
        (lookup.train2.stops.isNotEmpty ? lookup.train2.stops.last : null);

    if (boardStop == null ||
        arrStop == null ||
        depStop == null ||
        endStop == null) {
      return;
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final leg1Dep =
        boardStop.scheduledDepartureIso ?? boardStop.scheduledArrivalIso ?? nowIso;
    final leg1Arr =
        arrStop.scheduledArrivalIso ?? arrStop.scheduledDepartureIso ?? leg1Dep;
    final leg2Dep =
        depStop.scheduledDepartureIso ?? depStop.scheduledArrivalIso ?? leg1Arr;
    final leg2Arr =
        endStop.scheduledArrivalIso ?? endStop.scheduledDepartureIso ?? leg2Dep;

    setState(() {
      _creating = true;
      _error = null;
    });

    try {
      final snap = await widget.api.createJourney({
        'title':
            '${boardStop.stationCode} → ${arrStop.stationCode} → ${endStop.stationCode}',
        'initial_delay_minutes': arrStop.arrivalDelayMinutes,
        'preferences': PassengerPreferences(
          walkingSpeed: _walkingSpeed,
          hasHeavyLuggage: _walkingSpeed == 'luggage',
          needsAccessibility: _walkingSpeed == 'assisted',
          safetyBufferMinutes: int.tryParse(_bufferController.text) ?? 5,
        ).toJson(),
        'legs': [
          {
            'train_number': lookup.train1.trainNumber,
            'train_name': lookup.train1.trainName.isNotEmpty
                ? lookup.train1.trainName
                : lookup.train1.trainNumber,
            'journey_date': lookup.train1.startDate,
            'source_code': boardStop.stationCode,
            'source_name': boardStop.stationName,
            'destination_code': arrStop.stationCode,
            'destination_name': arrStop.stationName,
            'scheduled_departure': leg1Dep,
            'scheduled_arrival': leg1Arr,
            'platform': arrStop.platform,
          },
          {
            'train_number': lookup.train2.trainNumber,
            'train_name': lookup.train2.trainName.isNotEmpty
                ? lookup.train2.trainName
                : lookup.train2.trainNumber,
            'journey_date': lookup.train2.startDate,
            'source_code': depStop.stationCode,
            'source_name': depStop.stationName,
            'destination_code': endStop.stationCode,
            'destination_name': endStop.stationName,
            'scheduled_departure': leg2Dep,
            'scheduled_arrival': leg2Arr,
            'platform': depStop.platform,
          },
        ],
      });
      if (!mounted) return;
      Navigator.of(context).pop(snap);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _creating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lookup = _lookup;

    return Scaffold(
      appBar: AppBar(title: const Text('Add connecting trip')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Enter train numbers and start dates to fetch schedules, platforms, and live delays from NTES.',
            style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 14),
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
                const Text('First train',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _train1NoController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'Train number',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _pickDate(true),
                        child: Text('Date: ${_fmtDate(_train1Date)}'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('Connecting train',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _train2NoController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'Train number',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _pickDate(false),
                        child: Text('Date: ${_fmtDate(_train2Date)}'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _lookingUp ? null : _fetchTrainDetails,
                    child: Text(
                      _lookingUp
                          ? 'Fetching train details from NTES...'
                          : 'Fetch train details',
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
              ),
            ),
          ],

          if (lookup != null) ...[
            const SizedBox(height: 14),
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
                  Text(
                    '${lookup.train1.trainNumber} · ${lookup.train1.trainName}',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    lookup.train1.liveStatusBanner,
                    style:
                        const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${lookup.train2.trainNumber} · ${lookup.train2.trainName}',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    lookup.train2.liveStatusBanner,
                    style:
                        const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                  const Divider(height: 20),

                  if (lookup.commonStations.isNotEmpty) ...[
                    DropdownButtonFormField<String>(
                      value: _interchange1Code,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Common interchange station',
                        border: OutlineInputBorder(),
                      ),
                      items: lookup.commonStations
                          .map(
                            (cs) => DropdownMenuItem(
                              value: cs.stationCode,
                              child: Text(
                                '${cs.stationName} (${cs.stationCode})${cs.connectionGapMinutes != null ? ' · ${cs.connectionGapMinutes}m gap' : ''}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() {
                          _interchange1Code = v;
                          _interchange2Code = v;
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                  ],

                  DropdownButtonFormField<String>(
                    value: _boardingCode,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Boarding station (Train 1)',
                      border: OutlineInputBorder(),
                    ),
                    items: lookup.train1.stops
                        .map(
                          (s) => DropdownMenuItem(
                            value: s.stationCode,
                            child: Text('${s.stationName} (${s.stationCode})'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _boardingCode = v);
                    },
                  ),
                  const SizedBox(height: 12),

                  DropdownButtonFormField<String>(
                    value: _destCode,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Final destination (Train 2)',
                      border: OutlineInputBorder(),
                    ),
                    items: lookup.train2.stops
                        .map(
                          (s) => DropdownMenuItem(
                            value: s.stationCode,
                            child: Text('${s.stationName} (${s.stationCode})'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _destCode = v);
                    },
                  ),

                  const SizedBox(height: 12),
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
                            DropdownMenuItem(
                                value: 'fast', child: Text('Fast (0.8x)')),
                            DropdownMenuItem(
                                value: 'normal', child: Text('Normal (1.0x)')),
                            DropdownMenuItem(
                                value: 'luggage', child: Text('Luggage (1.3x)')),
                            DropdownMenuItem(
                                value: 'assisted',
                                child: Text('Assisted (1.6x)')),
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
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _creating ? null : _createTrip,
                      child:
                          Text(_creating ? 'Saving...' : 'Start monitoring'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
