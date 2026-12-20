import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/fogmode_models.dart';
import '../services/api_client.dart';

class PlatformMapEditorScreen extends StatefulWidget {
  final FogModeApiClient api;
  final String initialStationCode;
  final String initialStationName;

  const PlatformMapEditorScreen({
    super.key,
    required this.api,
    this.initialStationCode = 'JTJ',
    this.initialStationName = '',
  });

  @override
  State<PlatformMapEditorScreen> createState() =>
      _PlatformMapEditorScreenState();
}

class _PlatformMapEditorScreenState extends State<PlatformMapEditorScreen> {
  static const int _canvasW = 720;
  static const int _canvasH = 380;
  static const int _gridStep = 10;

  late String _stationCode;
  final _codeController = TextEditingController();
  final _nameController = TextEditingController();
  final _notesController = TextEditingController();
  final _numController = TextEditingController();
  final _labelController = TextEditingController();
  final _widthController = TextEditingController();
  final _heightController = TextEditingController();

  List<PlatformBlock> _blocks = [];
  String? _selectedId;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _stationCode = widget.initialStationCode.toUpperCase();
    _codeController.text = _stationCode;
    _nameController.text = widget.initialStationName;
    _loadStation(_stationCode);
  }

  @override
  void dispose() {
    _codeController.dispose();
    _nameController.dispose();
    _notesController.dispose();
    _numController.dispose();
    _labelController.dispose();
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  Future<void> _loadStation(String code) async {
    final clean = code.trim().toUpperCase();
    if (clean.isEmpty) return;

    setState(() {
      _stationCode = clean;
      _codeController.text = clean;
      _loading = true;
      _selectedId = null;
      _error = null;
    });

    final existing = await widget.api.getStationLayout(clean);
    if (!mounted) return;
    setState(() {
      if (existing != null) {
        _nameController.text = existing.stationName;
        _notesController.text = existing.notes;
        _blocks = List<PlatformBlock>.from(existing.blocks);
      } else {
        _nameController.text =
            clean == widget.initialStationCode.toUpperCase() &&
                    widget.initialStationName.isNotEmpty
                ? widget.initialStationName
                : clean;
        _notesController.clear();
        _blocks = [];
      }
      _loading = false;
    });
  }

  int _snap(double value, int maxVal) {
    final snapped = (value / _gridStep).round() * _gridStep;
    return math.max(0, math.min(maxVal, snapped));
  }

  String _nextPlatformNum() {
    int maxNum = 0;
    for (final b in _blocks) {
      if (b.kind != 'platform') continue;
      final n = int.tryParse(b.platformNumber);
      if (n != null && n > maxNum) maxNum = n;
    }
    return '${maxNum + 1}';
  }

  void _addBlock(String kind) {
    final isWalkway = kind == 'footbridge' || kind == 'underpass';
    final count = _blocks.length;
    final newBlock = PlatformBlock(
      id: 'blk-${DateTime.now().millisecondsSinceEpoch}-$count',
      kind: kind,
      platformNumber: kind == 'platform'
          ? _nextPlatformNum()
          : kind == 'footbridge'
              ? 'FOB'
              : kind == 'underpass'
                  ? 'SUB'
                  : 'ENT',
      label: kind == 'footbridge'
          ? 'Foot Overbridge'
          : kind == 'underpass'
              ? 'Underpass'
              : kind == 'entrance'
                  ? 'Entrance'
                  : '',
      x: isWalkway ? 260 : 60,
      y: isWalkway ? 30 : math.min(310, 40 + (count % 6) * 52),
      width: isWalkway ? 44 : 340,
      height: isWalkway ? 300 : 42,
    );
    setState(() {
      _blocks = [..._blocks, newBlock];
    });
    _selectBlock(newBlock);
  }

  void _selectBlock(PlatformBlock block) {
    setState(() {
      _selectedId = block.id;
      _numController.text = block.platformNumber;
      _labelController.text = block.label;
      _widthController.text = '${block.width}';
      _heightController.text = '${block.height}';
    });
  }

  void _updateSelected(PlatformBlock Function(PlatformBlock) transform) {
    if (_selectedId == null) return;
    setState(() {
      _blocks = _blocks
          .map((b) => b.id == _selectedId ? transform(b) : b)
          .toList();
    });
  }

  Future<void> _saveLayout() async {
    if (_blocks.isEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.api.saveStationLayout(
        StationLayout(
          stationCode: _stationCode,
          stationName: _nameController.text.trim().isNotEmpty
              ? _nameController.text.trim()
              : _stationCode,
          canvasWidth: _canvasW,
          canvasHeight: _canvasH,
          notes: _notesController.text.trim(),
          blocks: _blocks,
          confirmedCount: 0,
          incorrectCount: 0,
          feedbackNotes: const [],
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _blocks.where((b) => b.id == _selectedId).firstOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Create platform map'),
        actions: [
          TextButton(
            onPressed: (_saving || _blocks.isEmpty) ? null : _saveLayout,
            child: Text(_saving ? 'Saving...' : 'Save'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Station Code & Name
          Row(
            children: [
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _codeController,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Code',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => _loadStation(_codeController.text),
                child: const Text('Load'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Station name',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Add Block Buttons
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => _addBlock('platform'),
                child: const Text('+ Platform box'),
              ),
              OutlinedButton(
                onPressed: () => _addBlock('footbridge'),
                child: const Text('+ Footbridge'),
              ),
              OutlinedButton(
                onPressed: () => _addBlock('underpass'),
                child: const Text('+ Underpass'),
              ),
              OutlinedButton(
                onPressed: () => _addBlock('entrance'),
                child: const Text('+ Entrance'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Drag rectangular boxes to position them. Tap a box to change its platform number or size.',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 10),

          // Draggable 2D Canvas
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            AspectRatio(
              aspectRatio: _canvasW / _canvasH,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final sx = constraints.maxWidth / _canvasW;
                  final sy = constraints.maxHeight / _canvasH;

                  return GestureDetector(
                    onTap: () => setState(() => _selectedId = null),
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: CustomPaint(
                        painter: const _GridPainter(),
                        child: Stack(
                          children: _blocks.map((block) {
                            final isSelected = block.id == _selectedId;
                            final isWalkway = block.kind == 'footbridge' ||
                                block.kind == 'underpass';
                            Color bg = Colors.white;
                            Color border = const Color(0xFF475569);
                            if (block.kind == 'footbridge') {
                              bg = const Color(0xFFFFFBEB)
                                  .withValues(alpha: 0.9);
                              border = const Color(0xFFD97706);
                            } else if (block.kind == 'underpass') {
                              bg = const Color(0xFFE2E8F0)
                                  .withValues(alpha: 0.85);
                              border = const Color(0xFF64748B);
                            } else if (block.kind == 'entrance') {
                              bg = const Color(0xFFF1F5F9);
                            }

                            return Positioned(
                              left: block.x * sx,
                              top: block.y * sy,
                              width: block.width * sx,
                              height: block.height * sy,
                              child: GestureDetector(
                                onTap: () => _selectBlock(block),
                                onPanStart: (_) => _selectBlock(block),
                                onPanUpdate: (details) {
                                  setState(() {
                                    _blocks = _blocks.map((b) {
                                      if (b.id != block.id) return b;
                                      return b.copyWith(
                                        x: _snap(
                                          b.x + details.delta.dx / sx,
                                          _canvasW - b.width,
                                        ),
                                        y: _snap(
                                          b.y + details.delta.dy / sy,
                                          _canvasH - b.height,
                                        ),
                                      );
                                    }).toList();
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6),
                                  decoration: BoxDecoration(
                                    color: bg,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: isSelected
                                          ? const Color(0xFF0F172A)
                                          : border,
                                      width: isSelected ? 2.5 : 1.5,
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
                                            style: const TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        )
                                      : Align(
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            block.kind == 'platform'
                                                ? 'PF ${block.platformNumber}${block.label.isNotEmpty ? ' · ${block.label}' : ''}'
                                                : block.platformNumber,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

          if (selected != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller: _numController,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: selected.kind == 'platform'
                                ? 'Platform #'
                                : 'Code',
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (v) => _updateSelected(
                            (b) => b.copyWith(platformNumber: v),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _labelController,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Label',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) =>
                              _updateSelected((b) => b.copyWith(label: v)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _widthController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Width',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) {
                            final parsed = int.tryParse(v);
                            if (parsed != null && parsed >= 30) {
                              _updateSelected(
                                (b) => b.copyWith(
                                  width: math.min(680, parsed),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _heightController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Height',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) {
                            final parsed = int.tryParse(v);
                            if (parsed != null && parsed >= 24) {
                              _updateSelected(
                                (b) => b.copyWith(
                                  height: math.min(340, parsed),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () {
                          final w = selected.height;
                          final h = selected.width;
                          _widthController.text = '$w';
                          _heightController.text = '$h';
                          _updateSelected(
                            (b) => b.copyWith(width: w, height: h),
                          );
                        },
                        child: const Text('Rotate'),
                      ),
                      const SizedBox(width: 6),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _blocks = _blocks
                                .where((b) => b.id != selected.id)
                                .toList();
                            _selectedId = null;
                          });
                        },
                        child: const Text(
                          'Delete',
                          style: TextStyle(color: Color(0xFFB91C1C)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),
          TextField(
            controller: _notesController,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Navigation note for travellers (optional)',
              border: OutlineInputBorder(),
            ),
          ),

          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
            ),
          ],

          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: (_saving || _blocks.isEmpty) ? null : _saveLayout,
              child: Text(_saving ? 'Saving...' : 'Save platform map'),
            ),
          ),
        ],
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFEEF2F6)
      ..strokeWidth = 1;
    const step = 20.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
