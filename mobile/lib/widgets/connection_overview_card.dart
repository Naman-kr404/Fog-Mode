import 'package:flutter/material.dart';

import '../models/fogmode_models.dart';
import '../services/api_client.dart';

String formatClock(DateTime dt) {
  final h = dt.hour.toString().padLeft(2, '0');
  final m = dt.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

class ConnectionOverviewCard extends StatefulWidget {
  final JourneySnapshot snapshot;
  final FogModeApiClient api;

  const ConnectionOverviewCard({
    super.key,
    required this.snapshot,
    required this.api,
  });

  @override
  State<ConnectionOverviewCard> createState() => _ConnectionOverviewCardState();
}

class _ConnectionOverviewCardState extends State<ConnectionOverviewCard> {
  AlternateTrainsResponse? _alternates;
  bool _loadingAlts = false;
  String? _altError;
  String? _lastTrackedKey;

  @override
  void didUpdateWidget(covariant ConnectionOverviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newKey =
        '${widget.snapshot.journey.id}:${widget.snapshot.risk?.firstTrainExpectedArrival.toIso8601String()}';
    if (_lastTrackedKey != null && _lastTrackedKey != newKey) {
      _alternates = null;
      _altError = null;
    }
    _lastTrackedKey = newKey;
  }

  Future<void> _lookupAlternates() async {
    setState(() {
      _loadingAlts = true;
      _altError = null;
    });
    try {
      final res =
          await widget.api.findAlternateTrains(widget.snapshot.journey.id);
      if (!mounted) return;
      setState(() {
        _alternates = res;
        _loadingAlts = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _altError = e.toString();
        _loadingAlts = false;
      });
    }
  }

  ({Color bg, Color border, Color text, Color badgeBg, Color badgeText})
      _colorsForRisk(String level) {
    switch (level) {
      case 'critical':
        return (
          bg: const Color(0xFFFEF2F2),
          border: const Color(0xFFFECACA),
          text: const Color(0xFF7F1D1D),
          badgeBg: const Color(0xFFFEE2E2),
          badgeText: const Color(0xFF991B1B),
        );
      case 'high':
        return (
          bg: const Color(0xFFFFF7ED),
          border: const Color(0xFFFED7AA),
          text: const Color(0xFF7C2D12),
          badgeBg: const Color(0xFFFFEDD5),
          badgeText: const Color(0xFF9A3412),
        );
      case 'medium':
        return (
          bg: const Color(0xFFFFFBEB),
          border: const Color(0xFFFDE68A),
          text: const Color(0xFF78350F),
          badgeBg: const Color(0xFFFEF3C7),
          badgeText: const Color(0xFF92400E),
        );
      default:
        return (
          bg: const Color(0xFFECFDF5),
          border: const Color(0xFFA7F3D0),
          text: const Color(0xFF064E3B),
          badgeBg: const Color(0xFFD1FAE5),
          badgeText: const Color(0xFF065F46),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final risk = widget.snapshot.risk;
    final legs = widget.snapshot.journey.legs;
    if (risk == null || legs.length < 2) return const SizedBox.shrink();

    final leg1 = legs[0];
    final leg2 = legs[1];
    final delayMin = widget.snapshot.latestUpdate?.delayMinutes ?? 0;
    final missPct = (risk.missProbability * 100).round();
    final marginPositive = risk.connectionMarginMinutes >= 0;
    final palette = _colorsForRisk(risk.riskLevel);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Verdict Banner
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: palette.badgeBg,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            risk.riskLabel,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: palette.badgeText,
                            ),
                          ),
                        ),
                        Text(
                          '$missPct% miss risk',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Margin: ${marginPositive ? '+' : ''}${risk.connectionMarginMinutes.toStringAsFixed(1)} min',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                      Text(
                        '${risk.actualAvailableMinutes.toStringAsFixed(1)}m avail - ${risk.transfer.totalRequiredMinutes.toStringAsFixed(1)}m transfer',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.text.withValues(alpha: 0.75),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                risk.recommendation,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: palette.text,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                risk.reliabilityNote,
                style: TextStyle(
                  fontSize: 12,
                  color: palette.text.withValues(alpha: 0.8),
                ),
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: palette.border),
              const SizedBox(height: 8),
              InkWell(
                onTap: _loadingAlts ? null : _lookupAlternates,
                child: Text(
                  _loadingAlts
                      ? 'Finding later trains from ${leg2.sourceCode} to ${leg2.destinationCode} on NTES...'
                      : 'Look up later trains from ${leg2.sourceCode} to ${leg2.destinationCode} →',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.text,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ],
          ),
        ),

        if (_altError != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Text(
              _altError!,
              style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
            ),
          ),
        ],

        if (_alternates != null) ...[
          const SizedBox(height: 12),
          _buildAlternatesCard(_alternates!),
        ],

        const SizedBox(height: 12),

        // Journey Breakdown Card
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.snapshot.journey.title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Scheduled window: ${risk.scheduledConnectionMinutes.toStringAsFixed(0)} min · Available: ${risk.actualAvailableMinutes.toStringAsFixed(1)} min',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),
              _LegRow(
                subtitle: 'First train · #${leg1.trainNumber}',
                title: leg1.trainName,
                route: '${leg1.sourceCode} → ${leg1.destinationCode}',
                rightTop:
                    'Arr ${formatClock(risk.firstTrainExpectedArrival)} (sched ${formatClock(leg1.scheduledArrival)})',
                rightBottom:
                    '${delayMin > 0 ? '+$delayMin min late' : delayMin < 0 ? '$delayMin min early' : 'On time'} · PF ${risk.transfer.fromPlatform}',
              ),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),
              Container(
                color: const Color(0xFFF8FAFC),
                child: _LegRow(
                  subtitle: 'Platform transfer at ${risk.transfer.stationCode}',
                  title:
                      'Platform ${risk.transfer.fromPlatform} → Platform ${risk.transfer.toPlatform}',
                  route: risk.transfer.transferExplanation,
                  rightTop:
                      '${risk.transfer.adjustedTransferMinutes.toStringAsFixed(0)}m walk + ${risk.transfer.safetyBufferMinutes.toStringAsFixed(0)}m buf = ${risk.transfer.totalRequiredMinutes.toStringAsFixed(0)}m',
                  rightBottom:
                      'Margin: ${marginPositive ? '+' : ''}${risk.connectionMarginMinutes.toStringAsFixed(1)} min',
                  rightBottomColor: marginPositive
                      ? const Color(0xFF047857)
                      : const Color(0xFFB91C1C),
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),
              _LegRow(
                subtitle: 'Connecting train · #${leg2.trainNumber}',
                title: leg2.trainName,
                route: '${leg2.sourceCode} → ${leg2.destinationCode}',
                rightTop: 'Dep ${formatClock(leg2.scheduledDeparture)}',
                rightBottom: 'Platform ${risk.transfer.toPlatform}',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAlternatesCard(AlternateTrainsResponse alt) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Alternate trains: ${alt.originCode} → ${alt.destinationCode} (NTES)',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        'Earliest after Train 1 arrives (${formatClock(alt.firstTrainExpectedArrival)}). Needs ~${alt.requiredTransferMinutes.toStringAsFixed(0)}m transfer.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _alternates = null),
                  child: const Text('Hide'),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          if (alt.trains.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'No later trains found on NTES for this corridor.',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            )
          else
            ...alt.trains.map(
              (tr) => Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '#${tr.trainNumber} ${tr.trainName}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              if (tr.isNextDay)
                                _pill('Next day', const Color(0xFFF1F5F9),
                                    const Color(0xFF334155)),
                              _pill(
                                tr.canMakeTransfer
                                    ? 'Catchable'
                                    : 'Tight transfer',
                                tr.canMakeTransfer
                                    ? const Color(0xFFD1FAE5)
                                    : const Color(0xFFFEF3C7),
                                tr.canMakeTransfer
                                    ? const Color(0xFF065F46)
                                    : const Color(0xFF92400E),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${tr.scheduleInfo}${tr.classes.isNotEmpty ? ' · ${tr.classes}' : ''}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${tr.departureTimeText} → ${tr.arrivalTimeText}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          '+${tr.minutesAfterArrival}m after Train 1',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pill(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}

class _LegRow extends StatelessWidget {
  final String subtitle;
  final String title;
  final String route;
  final String rightTop;
  final String rightBottom;
  final Color? rightBottomColor;

  const _LegRow({
    required this.subtitle,
    required this.title,
    required this.route,
    required this.rightTop,
    required this.rightBottom,
    this.rightBottomColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      route,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    rightTop,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    rightBottom,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: rightBottomColor ?? const Color(0xFF334155),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
