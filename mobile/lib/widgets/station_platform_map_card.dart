import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/fogmode_models.dart';
import '../services/api_client.dart';

class StationPlatformMapCard extends StatefulWidget {
  final String defaultStationCode;
  final String defaultStationName;
  final String fromPlatform;
  final String toPlatform;
  final FogModeApiClient api;
  final void Function(String stationCode, String stationName) onCreateMapClick;

  const StationPlatformMapCard({
    super.key,
    required this.defaultStationCode,
    required this.defaultStationName,
    required this.fromPlatform,
    required this.toPlatform,
    required this.api,
    required this.onCreateMapClick,
  });

  @override
  State<StationPlatformMapCard> createState() => _StationPlatformMapCardState();
}

class _StationPlatformMapCardState extends State<StationPlatformMapCard> {
  late String _stationCode;
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _flagCommentController = TextEditingController();

  StationLayout? _layout;
  List<String> _savedCodes = [];
  bool _loading = true;
  bool _submittingFeedback = false;
  String _feedbackStep = 'idle'; // idle, flagging, submitted
  String? _feedbackStatus; // accurate, incorrect

  @override
  void initState() {
    super.initState();
    _stationCode = widget.defaultStationCode.toUpperCase();
    _codeController.text = _stationCode;
    _loadData();
  }

  @override
  void didUpdateWidget(covariant StationPlatformMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.defaultStationCode.toUpperCase() !=
        widget.defaultStationCode.toUpperCase()) {
      _stationCode = widget.defaultStationCode.toUpperCase();
      _codeController.text = _stationCode;
      _feedbackStep = 'idle';
      _feedbackStatus = null;
      _flagCommentController.clear();
      _loadData();
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _flagCommentController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        widget.api.getCombinedStationLayout(_stationCode),
        widget.api.listStationLayouts(),
      ]);
      if (!mounted) return;
      setState(() {
        _layout = results[0] as StationLayout?;
        _savedCodes = (results[1] as List<StationLayout>)
            .map((e) => e.stationCode)
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _openStation(String raw) {
    final clean = raw.trim().toUpperCase();
    if (clean.isEmpty) return;
    setState(() {
      _stationCode = clean;
      _codeController.text = clean;
      _feedbackStep = 'idle';
      _feedbackStatus = null;
      _flagCommentController.clear();
    });
    _loadData();
  }

  Future<void> _sendFeedback({required bool accurate, String comment = ''}) async {
    if (_layout == null) return;
    setState(() => _submittingFeedback = true);
    try {
      final updated = await widget.api.submitLayoutFeedback(
        _layout!.stationCode,
        accurate: accurate,
        comment: comment,
      );
      if (!mounted) return;
      setState(() {
        _layout = updated;
        _submittingFeedback = false;
        _feedbackStep = 'submitted';
        _feedbackStatus = accurate ? 'accurate' : 'incorrect';
        _flagCommentController.clear();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _submittingFeedback = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isInterchange =
        _stationCode == widget.defaultStationCode.toUpperCase();
    final layout = _layout;
    final confirmed = layout?.confirmedCount ?? 0;
    final incorrect = layout?.incorrectCount ?? 0;
    final flagged = incorrect > confirmed;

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
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Station platform map · $_stationCode',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F172A),
                ),
              ),
              if (layout != null && (confirmed > 0 || incorrect > 0))
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: flagged
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFD1FAE5),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    flagged
                        ? 'Flagged inaccurate ($incorrect)'
                        : 'Verified accurate ($confirmed)',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: flagged
                          ? const Color(0xFF92400E)
                          : const Color(0xFF065F46),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${layout?.stationName.isNotEmpty == true ? layout!.stationName : (isInterchange && widget.defaultStationName.isNotEmpty ? widget.defaultStationName : _stationCode)}'
            '${isInterchange && widget.fromPlatform.isNotEmpty ? ' · PF ${widget.fromPlatform} → PF ${widget.toPlatform}' : ''}',
            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 10),

          // Station switcher row
          Row(
            children: [
              if (_savedCodes.isNotEmpty) ...[
                DropdownButton<String>(
                  value: _savedCodes.contains(_stationCode) ? _stationCode : null,
                  hint: Text(
                    'Saved (${_savedCodes.length})',
                    style: const TextStyle(fontSize: 12),
                  ),
                  items: _savedCodes
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) _openStation(v);
                  },
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: TextField(
                  controller: _codeController,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Station code (e.g. JTJ)',
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  style: const TextStyle(fontSize: 13),
                  onSubmitted: _openStation,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => _openStation(_codeController.text),
                child: const Text('View'),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'Checking for station map...',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
              ),
            )
          else if (layout == null || layout.blocks.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFCBD5E1)),
              ),
              child: Column(
                children: [
                  Text(
                    'No station map exists for $_stationCode',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'No user has created a platform layout for this station yet.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => widget.onCreateMapClick(
                      _stationCode,
                      isInterchange ? widget.defaultStationName : _stationCode,
                    ),
                    child: const Text('Create platform map'),
                  ),
                ],
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildCanvas(layout, isInterchange),
                if (layout.verifiedCount > 0 || layout.unverifiedCount > 0) ...[
                  const SizedBox(height: 8),
                  _buildVerificationBar(layout),
                ],
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        layout.notes.isNotEmpty
                            ? layout.notes
                            : 'User-created station platform layout.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => widget.onCreateMapClick(
                        layout.stationCode,
                        layout.stationName,
                      ),
                      child: const Text('Update placement'),
                    ),
                  ],
                ),
                const Divider(height: 16, color: Color(0xFFE2E8F0)),
                _buildFeedbackSection(layout),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildCanvas(StationLayout layout, bool isInterchange) {
    final cw = layout.canvasWidth.toDouble();
    final ch = layout.canvasHeight.toDouble();

    PlatformBlock? findPlatform(String pf) {
      if (!isInterchange || pf.isEmpty || pf == 'TBD') return null;
      for (final b in layout.blocks) {
        if (b.kind == 'platform' &&
            b.platformNumber.trim().toLowerCase() == pf.trim().toLowerCase()) {
          return b;
        }
      }
      return null;
    }

    final fromBlock = findPlatform(widget.fromPlatform);
    final toBlock = findPlatform(widget.toPlatform);

    return AspectRatio(
      aspectRatio: cw / ch,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final sx = constraints.maxWidth / cw;
          final sy = constraints.maxHeight / ch;

          return Container(
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Stack(
              children: [
                ...layout.blocks.map((block) {
                  final isFrom = fromBlock?.id == block.id;
                  final isTo = toBlock?.id == block.id;
                  final isWalkway =
                      block.kind == 'footbridge' || block.kind == 'underpass';

                  Color bg = Colors.white;
                  Color border = const Color(0xFF94A3B8);
                  if (block.isVerifiedMatch) {
                    bg = const Color(0xFFECFDF5);
                    border = const Color(0xFF059669);
                  } else if (block.isUnverified) {
                    bg = const Color(0xFFFEF2F2);
                    border = const Color(0xFFDC2626);
                  } else if (isFrom) {
                    bg = const Color(0xFFEFF6FF);
                    border = const Color(0xFF2563EB);
                  } else if (isTo) {
                    bg = const Color(0xFFECFDF5);
                    border = const Color(0xFF059669);
                  } else if (block.kind == 'footbridge') {
                    bg = const Color(0xFFFFFBEB).withValues(alpha: 0.9);
                    border = const Color(0xFFD97706);
                  } else if (block.kind == 'underpass') {
                    bg = const Color(0xFFE2E8F0).withValues(alpha: 0.85);
                    border = const Color(0xFF64748B);
                  }

                  return Positioned(
                    left: block.x * sx,
                    top: block.y * sy,
                    width: block.width * sx,
                    height: block.height * sy,
                    child: InkWell(
                      onTap: block.isUnverified
                          ? () => _showUpdatePlacementDialog(layout, block)
                          : null,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: border,
                            width: (isFrom || isTo) ? 2.2 : 1.5,
                          ),
                        ),
                        child: isWalkway
                            ? Center(
                                child: Text(
                                  block.label.isNotEmpty
                                      ? block.label
                                      : block.platformNumber,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w600,
                                    color: block.isUnverified
                                        ? const Color(0xFF991B1B)
                                        : block.isVerifiedMatch
                                            ? const Color(0xFF065F46)
                                            : const Color(0xFF0F172A),
                                  ),
                                ),
                              )
                            : Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Text(
                                      block.kind == 'platform'
                                          ? 'PF ${block.platformNumber}${block.label.isNotEmpty ? ' · ${block.label}' : ''}'
                                          : block.platformNumber,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: block.isUnverified
                                            ? const Color(0xFF991B1B)
                                            : block.isVerifiedMatch
                                                ? const Color(0xFF064E3B)
                                                : const Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                  if (block.isUnverified)
                                    _tag('Unverified', const Color(0xFFDC2626))
                                  else if (block.isVerifiedMatch)
                                    _tag('Verified', const Color(0xFF059669)),
                                  if (isFrom)
                                    _tag('Train 1', const Color(0xFF2563EB)),
                                  if (isTo)
                                    _tag('Train 2', const Color(0xFF059669)),
                                ],
                              ),
                      ),
                    ),
                  );
                }),
                if (fromBlock != null &&
                    toBlock != null &&
                    fromBlock.id != toBlock.id)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _WalkingPathPainter(
                          start: Offset(
                            (fromBlock.x + fromBlock.width * 0.72) * sx,
                            (fromBlock.y + fromBlock.height / 2) * sy,
                          ),
                          end: Offset(
                            (toBlock.x + toBlock.width * 0.72) * sx,
                            (toBlock.y + toBlock.height / 2) * sy,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildVerificationBar(StationLayout layout) {
    final unverified = layout.blocks.where((b) => b.isUnverified).toList();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: unverified.isNotEmpty
            ? const Color(0xFFFEF2F2)
            : const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: unverified.isNotEmpty
              ? const Color(0xFFFECACA)
              : const Color(0xFFA7F3D0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Green: ${layout.verifiedCount} verified · Red: ${layout.unverifiedCount} unverified',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: unverified.isNotEmpty
                      ? const Color(0xFF991B1B)
                      : const Color(0xFF065F46),
                ),
              ),
              if (unverified.isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () =>
                      _showUpdatePlacementDialog(layout, unverified.first),
                  child: const Text(
                    'Update placement',
                    style: TextStyle(fontSize: 11, color: Color(0xFFB91C1C)),
                  ),
                ),
            ],
          ),
          if (unverified.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Text(
                'Tap any red block to update its placement or match crowdsourced coordinates.',
                style: TextStyle(fontSize: 11, color: Color(0xFF7F1D1D)),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showUpdatePlacementDialog(
    StationLayout layout,
    PlatformBlock block,
  ) async {
    final suggested = block.suggestedPlacement;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          block.kind == 'platform'
              ? 'Unverified: PF ${block.platformNumber}'
              : 'Unverified: ${block.label.isNotEmpty ? block.label : block.kind}',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              block.verificationNote.isNotEmpty
                  ? block.verificationNote
                  : 'No matching crowdsourced placement found.',
              style: const TextStyle(fontSize: 13),
            ),
            if (suggested != null) ...[
              const SizedBox(height: 8),
              Text(
                'Crowdsourced placement: x=${suggested.x}, y=${suggested.y} (${suggested.width}x${suggested.height})',
                style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, 'editor'),
            child: const Text('Update placement'),
          ),
          if (suggested != null)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'snap'),
              child: const Text('Use crowdsourced'),
            ),
        ],
      ),
    );

    if (!mounted || action == null) return;
    if (action == 'editor') {
      widget.onCreateMapClick(layout.stationCode, layout.stationName);
      return;
    }
    if (action == 'snap' && suggested != null) {
      await _applyCrowdsourcedPlacement(layout, block, suggested);
    }
  }

  Future<void> _applyCrowdsourcedPlacement(
    StationLayout layout,
    PlatformBlock targetBlock,
    BlockPlacement suggested,
  ) async {
    final existingManual = await widget.api.getStationLayout(layout.stationCode);
    final base = existingManual ??
        StationLayout(
          stationCode: layout.stationCode,
          stationName: layout.stationName,
          canvasWidth: layout.canvasWidth,
          canvasHeight: layout.canvasHeight,
          notes: layout.notes,
          blocks: const <PlatformBlock>[],
          confirmedCount: 0,
          incorrectCount: 0,
          feedbackNotes: const <String>[],
        );

    var replaced = false;
    final nextBlocks = base.blocks.map((b) {
      final sameId = b.id == targetBlock.id;
      final sameKindPf = b.kind == targetBlock.kind &&
          b.platformNumber.toLowerCase() ==
              targetBlock.platformNumber.toLowerCase();
      if (sameId || sameKindPf) {
        replaced = true;
        return b.copyWith(
          x: suggested.x,
          y: suggested.y,
          width: suggested.width,
          height: suggested.height,
        );
      }
      return b;
    }).toList();

    if (!replaced) {
      nextBlocks.add(
        targetBlock.copyWith(
          x: suggested.x,
          y: suggested.y,
          width: suggested.width,
          height: suggested.height,
        ),
      );
    }

    await widget.api.saveStationLayout(base.copyWith(blocks: nextBlocks));
    if (mounted) {
      await _loadData();
    }
  }

  Widget _tag(String label, Color color) {
    return Container(
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _buildFeedbackSection(StationLayout layout) {
    if (_feedbackStep == 'submitted') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  _feedbackStatus == 'accurate'
                      ? 'Thanks for confirming! (${layout.confirmedCount} confirmed, ${layout.incorrectCount} flagged)'
                      : 'Thanks — feedback saved (${layout.confirmedCount} confirmed, ${layout.incorrectCount} flagged).',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF334155),
                  ),
                ),
              ),
              if (_feedbackStatus == 'incorrect')
                TextButton(
                  onPressed: () => widget.onCreateMapClick(
                    layout.stationCode,
                    layout.stationName,
                  ),
                  child: const Text('Fix map →'),
                ),
            ],
          ),
          if (layout.feedbackNotes.isNotEmpty)
            Text(
              'Latest note: "${layout.feedbackNotes.first}"',
              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
            ),
        ],
      );
    }

    if (_feedbackStep == 'flagging') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'What is incorrect in this map? (optional)',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _flagCommentController,
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'e.g. PF 4 and PF 5 are on the other side',
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton(
                onPressed: _submittingFeedback
                    ? null
                    : () => _sendFeedback(
                          accurate: false,
                          comment: _flagCommentController.text,
                        ),
                child: Text(_submittingFeedback ? 'Saving...' : 'Submit'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => setState(() => _feedbackStep = 'idle'),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Is the platform map shown correct?',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF334155),
                ),
              ),
            ),
            Row(
              children: [
                OutlinedButton(
                  onPressed: _submittingFeedback
                      ? null
                      : () => _sendFeedback(accurate: true),
                  child: const Text('Yes'),
                ),
                const SizedBox(width: 6),
                OutlinedButton(
                  onPressed: _submittingFeedback
                      ? null
                      : () => setState(() => _feedbackStep = 'flagging'),
                  child: const Text('No'),
                ),
              ],
            ),
          ],
        ),
        if (layout.feedbackNotes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Latest note: "${layout.feedbackNotes.first}"',
              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
            ),
          ),
      ],
    );
  }
}

class _WalkingPathPainter extends CustomPainter {
  final Offset start;
  final Offset end;

  _WalkingPathPainter({required this.start, required this.end});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke;

    const dashWidth = 6.0;
    const dashSpace = 4.0;
    final total = (end - start).distance;
    if (total <= 0) return;

    final dir = (end - start) / total;
    double dist = 0;
    while (dist < total) {
      final next = math.min(dist + dashWidth, total);
      canvas.drawLine(start + dir * dist, start + dir * next, paint);
      dist += dashWidth + dashSpace;
    }

    // Arrowhead
    final angle = math.atan2(end.dy - start.dy, end.dx - start.dx);
    const arrowLen = 8.0;
    final p1 = Offset(
      end.dx - arrowLen * math.cos(angle - 0.45),
      end.dy - arrowLen * math.sin(angle - 0.45),
    );
    final p2 = Offset(
      end.dx - arrowLen * math.cos(angle + 0.45),
      end.dy - arrowLen * math.sin(angle + 0.45),
    );
    canvas.drawLine(end, p1, paint);
    canvas.drawLine(end, p2, paint);
  }

  @override
  bool shouldRepaint(covariant _WalkingPathPainter oldDelegate) =>
      start != oldDelegate.start || end != oldDelegate.end;
}
