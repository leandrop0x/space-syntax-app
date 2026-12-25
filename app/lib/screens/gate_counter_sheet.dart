// v1.3b: On-Site Field Gate Counter & Live Empirical Validation (R² / Spearman ρ).
//
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../gate_counts.dart';
import '../models.dart';

const _bg = Color(0xFF0C1015);
const _panel = Color(0xFF161B22);
const _border = Color(0xFF28303D);
const _teal = Color(0xFF3FB3C6);
const _mint = Color(0xFF7BE38B);
const _gold = Color(0xFFF2C94C);
const _text = Color(0xFFE6EDF3);
const _muted = Color(0xFF8B949E);

class GateCounterSheet extends StatefulWidget {
  final StudyResults results;
  final String studyDir;
  final SegmentResult? initialSegment;
  final String activeMeasureKey;
  final List<GateCount> initialGates;
  final ValueChanged<List<GateCount>> onGatesChanged;

  const GateCounterSheet({
    super.key,
    required this.results,
    required this.studyDir,
    required this.activeMeasureKey,
    required this.initialGates,
    required this.onGatesChanged,
    this.initialSegment,
  });

  @override
  State<GateCounterSheet> createState() => _GateCounterSheetState();
}

class _GateCounterSheetState extends State<GateCounterSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  late List<GateCount> _gates = List.of(widget.initialGates);

  // Active clicker state
  late final SegmentResult? _targetSeg = widget.initialSegment ??
      (widget.results.segments.isNotEmpty
          ? widget.results.segments.firstWhere(
              (s) => s.inStudy,
              orElse: () => widget.results.segments.first,
            )
          : null);
  int _durationSec = 300; // 5 min default
  int _remainingSec = 300;
  int _ped = 0;
  int _bike = 0;
  int _veh = 0;
  String _tag = 'AM Peak';
  Timer? _timer;
  bool _running = false;

  // Validation tab state
  String _valMode = 'ped';
  late String _valMeasureKey = widget.activeMeasureKey;

  @override
  void dispose() {
    _timer?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  void _toggleTimer() {
    if (_running) {
      _timer?.cancel();
      setState(() => _running = false);
      return;
    }
    if (_remainingSec <= 0) _remainingSec = _durationSec;
    setState(() => _running = true);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_remainingSec <= 1) {
        t.cancel();
        setState(() {
          _remainingSec = 0;
          _running = false;
        });
      } else {
        setState(() => _remainingSec--);
      }
    });
  }

  void _setDuration(int sec) {
    _timer?.cancel();
    setState(() {
      _running = false;
      _durationSec = sec;
      _remainingSec = sec;
    });
  }

  void _resetCounts() {
    _timer?.cancel();
    setState(() {
      _running = false;
      _remainingSec = _durationSec;
      _ped = 0;
      _bike = 0;
      _veh = 0;
    });
  }

  void _saveGate() {
    final seg = _targetSeg;
    if (seg == null) return;
    final mid = seg.pts.isNotEmpty ? seg.pts[seg.pts.length ~/ 2] : Offset.zero;
    final (lat, lon) = widget.results.latLonFromLocal(mid);
    final elapsed = _durationSec - _remainingSec;
    final effSec = elapsed >= 15 ? elapsed : _durationSec;
    final nextNum = _gates.length + 1;
    final gate = GateCount(
      id: 'g_${DateTime.now().millisecondsSinceEpoch}',
      label: 'G$nextNum',
      segmentId: seg.id,
      segmentName: seg.name,
      lat: lat,
      lon: lon,
      startedUtc: DateTime.now().toUtc().toIso8601String(),
      durationSec: effSec,
      ped: _ped,
      bike: _bike,
      veh: _veh,
      tag: _tag,
    );
    final updated = [..._gates, gate];
    saveGateCounts(widget.studyDir, updated);
    widget.onGatesChanged(updated);
    setState(() {
      _gates = updated;
      _ped = 0;
      _bike = 0;
      _veh = 0;
      _remainingSec = _durationSec;
      _running = false;
    });
    _timer?.cancel();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Saved ${gate.label} (${gate.ratePerHour(mode: 'ped').round()} ped/hr) on ${seg.name ?? seg.id}',
        ),
      ),
    );
  }

  void _deleteGate(String id) {
    final updated = _gates.where((g) => g.id != id).toList();
    saveGateCounts(widget.studyDir, updated);
    widget.onGatesChanged(updated);
    setState(() => _gates = updated);
  }

  String _fmtClock(int s) {
    final m = s ~/ 60;
    final r = s % 60;
    return '${m.toString().padLeft(2, '0')}:${r.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.84;
    return Container(
      height: h,
      decoration: const BoxDecoration(
        color: _bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        border: Border(top: BorderSide(color: _border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            child: Row(
              children: [
                const Icon(Icons.directions_walk, color: _teal, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Field Gate Counter & Validation (R²)',
                    style: TextStyle(
                      color: _text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '${_gates.length} gates',
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 12,
                    fontFamily: 'IBMPlexMono',
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: _muted, size: 20),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          TabBar(
            controller: _tabs,
            indicatorColor: _teal,
            labelColor: _teal,
            unselectedLabelColor: _muted,
            tabs: const [
              Tab(text: 'Field Clicker'),
              Tab(text: 'R² / Spearman Validation'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _buildClickerTab(),
                _buildValidationTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClickerTab() {
    final seg = _targetSeg;
    final elapsed = _durationSec - _remainingSec;
    final effSec = elapsed >= 15 ? elapsed : _durationSec;
    final pedHr = (_ped * 3600.0 / effSec).round();
    final vehHr = (_veh * 3600.0 / effSec).round();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _border),
          ),
          child: Row(
            children: [
              const Icon(Icons.place, color: _gold, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      seg?.name ?? 'Unnamed street (${seg?.id ?? '-'})',
                      style: const TextStyle(
                        color: _text,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      seg == null
                          ? 'Tap any street on the map first'
                          : '${widget.activeMeasureKey}: ${seg.values[widget.activeMeasureKey]?.toStringAsFixed(3) ?? '-'} · ${seg.lengthM.round()} m',
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 11,
                        fontFamily: 'IBMPlexMono',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Duration + Tag row
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final mins in const [2, 5, 10])
              ChoiceChip(
                label: Text('$mins min'),
                selected: _durationSec == mins * 60,
                onSelected: (_) => _setDuration(mins * 60),
              ),
            const SizedBox(width: 8),
            for (final t in const ['AM Peak', 'Lunch', 'PM Peak', 'Weekend'])
              ChoiceChip(
                label: Text(t),
                selected: _tag == t,
                onSelected: (_) => setState(() => _tag = t),
              ),
          ],
        ),
        const SizedBox(height: 14),
        // Countdown timer bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: _panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _running ? _teal : _border),
          ),
          child: Row(
            children: [
              Text(
                _fmtClock(_remainingSec),
                style: TextStyle(
                  color: _running ? _teal : _text,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'IBMPlexMono',
                ),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _toggleTimer,
                icon: Icon(_running ? Icons.pause : Icons.play_arrow, size: 18),
                label: Text(_running ? 'Pause' : 'Start'),
                style: FilledButton.styleFrom(
                  backgroundColor: _running ? const Color(0xFF475569) : _teal,
                  foregroundColor: _bg,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Reset count & timer',
                onPressed: _resetCounts,
                icon: const Icon(Icons.refresh, color: _muted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Giant thumb-friendly tally buttons
        Row(
          children: [
            Expanded(
              child: _tallyButton(
                label: 'Pedestrian',
                count: _ped,
                sub: '$pedHr / hr',
                color: _mint,
                onTap: () => setState(() => _ped++),
                onMinus: () => setState(() => _ped = math.max(0, _ped - 1)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _tallyButton(
                label: 'Cyclist',
                count: _bike,
                sub: '${(_bike * 3600.0 / effSec).round()} / hr',
                color: _teal,
                onTap: () => setState(() => _bike++),
                onMinus: () => setState(() => _bike = math.max(0, _bike - 1)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _tallyButton(
                label: 'Vehicle',
                count: _veh,
                sub: '$vehHr / hr',
                color: _gold,
                onTap: () => setState(() => _veh++),
                onMinus: () => setState(() => _veh = math.max(0, _veh - 1)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: seg != null && (_ped + _bike + _veh) > 0 ? _saveGate : null,
            icon: const Icon(Icons.check_circle_outline),
            label: Text(
              'Save Gate G${_gates.length + 1} (${_ped + _bike + _veh} total)',
            ),
            style: FilledButton.styleFrom(
              backgroundColor: _teal,
              foregroundColor: _bg,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
        if (_gates.isNotEmpty) ...[
          const SizedBox(height: 18),
          const Text(
            'RECORDED FIELD GATES',
            style: TextStyle(
              color: _muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 8),
          for (final g in _gates.reversed)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _panel,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _border),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: _gold.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      g.label,
                      style: const TextStyle(
                        color: _gold,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'IBMPlexMono',
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          g.segmentName ?? g.segmentId,
                          style: const TextStyle(color: _text, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${g.ratePerHour(mode: 'ped').round()} ped/hr · ${g.ratePerHour(mode: 'veh').round()} veh/hr · ${g.tag}',
                          style: const TextStyle(
                            color: _muted,
                            fontSize: 11,
                            fontFamily: 'IBMPlexMono',
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: _muted, size: 18),
                    onPressed: () => _deleteGate(g.id),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _tallyButton({
    required String label,
    required int count,
    required String sub,
    required Color color,
    required VoidCallback onTap,
    required VoidCallback onMinus,
  }) {
    return Material(
      color: _panel,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onLongPress: onMinus,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Column(
            children: [
              Text(
                '+1 $label',
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '$count',
                style: const TextStyle(
                  color: _text,
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'IBMPlexMono',
                ),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                style: const TextStyle(
                  color: _muted,
                  fontSize: 11,
                  fontFamily: 'IBMPlexMono',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildValidationTab() {
    final ranked = rankAllRadiiValidation(
      widget.results,
      _gates,
      mode: _valMode,
    );
    final current = ranked.firstWhere(
      (r) => r.measureKey == _valMeasureKey,
      orElse: () => correlateGates(
        widget.results,
        _gates,
        _valMeasureKey,
        mode: _valMode,
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final entry in const [
              ('ped', 'Pedestrians'),
              ('veh', 'Vehicles'),
              ('bike', 'Cyclists'),
              ('all', 'All modes'),
            ])
              ChoiceChip(
                label: Text(entry.$2),
                selected: _valMode == entry.$1,
                onSelected: (_) => setState(() => _valMode = entry.$1),
              ),
          ],
        ),
        const SizedBox(height: 12),
        // Headline R² / Spearman ρ card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _border),
          ),
          child: current.n < 3
              ? Text(
                  'Record at least 3 field gate counts on distinct streets to compute live R² and Spearman ρ (currently ${current.n}).',
                  style: const TextStyle(color: _muted, fontSize: 13),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _statPill(
                      'R² (log rate)',
                      current.rSquared.isFinite
                          ? current.rSquared.toStringAsFixed(3)
                          : '—',
                      _teal,
                    ),
                    _statPill(
                      'Pearson r',
                      current.pearsonR.isFinite
                          ? current.pearsonR.toStringAsFixed(3)
                          : '—',
                      _text,
                    ),
                    _statPill(
                      'Spearman ρ',
                      current.spearmanRho.isFinite
                          ? current.spearmanRho.toStringAsFixed(3)
                          : '—',
                      _mint,
                    ),
                    _statPill('Gates n', '${current.n}', _gold),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        // Scatterplot
        Container(
          height: 210,
          padding: const EdgeInsets.fromLTRB(12, 12, 16, 10),
          decoration: BoxDecoration(
            color: _panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _border),
          ),
          child: CustomPaint(
            painter: _ScatterPainter(current),
            child: const SizedBox.expand(),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'BEST-FIT MEASURE & RADIUS RANKING',
          style: TextStyle(
            color: _muted,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        for (final r in ranked)
          InkWell(
            onTap: () => setState(() => _valMeasureKey = r.measureKey),
            child: Container(
              margin: const EdgeInsets.only(bottom: 5),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: r.measureKey == _valMeasureKey
                    ? _teal.withValues(alpha: 0.14)
                    : _panel,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: r.measureKey == _valMeasureKey ? _teal : _border,
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 112,
                    child: Text(
                      r.measureKey,
                      style: const TextStyle(
                        color: _text,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'IBMPlexMono',
                        fontSize: 12,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      'R² = ${r.rSquared.isFinite ? r.rSquared.toStringAsFixed(3) : '—'}',
                      style: const TextStyle(
                        color: _teal,
                        fontFamily: 'IBMPlexMono',
                        fontSize: 12,
                      ),
                    ),
                  ),
                  Text(
                    'ρ = ${r.spearmanRho.isFinite ? r.spearmanRho.toStringAsFixed(3) : '—'}',
                    style: const TextStyle(
                      color: _mint,
                      fontFamily: 'IBMPlexMono',
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _statPill(String label, String value, Color color) => Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              fontFamily: 'IBMPlexMono',
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: _muted, fontSize: 11)),
        ],
      );
}

class _ScatterPainter extends CustomPainter {
  final ValidationResult val;
  _ScatterPainter(this.val);

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTWH(34, 8, size.width - 42, size.height - 28);
    final axisPaint = Paint()
      ..color = const Color(0xFF334155)
      ..strokeWidth = 1.0;
    canvas.drawLine(plot.bottomLeft, plot.bottomRight, axisPaint);
    canvas.drawLine(plot.topLeft, plot.bottomLeft, axisPaint);

    if (val.points.isEmpty) {
      final tp = TextPainter(
        text: const TextSpan(
          text: 'No field gates plotted yet',
          style: TextStyle(color: _muted, fontSize: 12),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(plot.center.dx - tp.width / 2, plot.center.dy - tp.height / 2),
      );
      return;
    }

    var minX = val.points.first.x, maxX = val.points.first.x;
    var minY = val.points.first.yLog, maxY = val.points.first.yLog;
    for (final p in val.points) {
      minX = math.min(minX, p.x);
      maxX = math.max(maxX, p.x);
      minY = math.min(minY, p.yLog);
      maxY = math.max(maxY, p.yLog);
    }
    if ((maxX - minX).abs() < 1e-6) {
      minX -= 0.1;
      maxX += 0.1;
    }
    if ((maxY - minY).abs() < 1e-6) {
      minY -= 0.1;
      maxY += 0.1;
    }
    final padX = (maxX - minX) * 0.1;
    final padY = (maxY - minY) * 0.12;
    minX -= padX;
    maxX += padX;
    minY = math.max(0.0, minY - padY);
    maxY += padY;

    Offset toScreen(double x, double y) => Offset(
          plot.left + (x - minX) / (maxX - minX) * plot.width,
          plot.bottom - (y - minY) / (maxY - minY) * plot.height,
        );

    // Best-fit OLS line
    if (val.valid) {
      final y0 = val.slope * minX + val.intercept;
      final y1 = val.slope * maxX + val.intercept;
      final linePaint = Paint()
        ..color = _teal.withValues(alpha: 0.75)
        ..strokeWidth = 1.6;
      canvas.drawLine(
        toScreen(minX, y0.clamp(minY, maxY)),
        toScreen(maxX, y1.clamp(minY, maxY)),
        linePaint,
      );
    }

    // Gate dots + labels
    final dotPaint = Paint()..color = _gold;
    for (final p in val.points) {
      final pos = toScreen(p.x, p.yLog);
      canvas.drawCircle(pos, 4.5, dotPaint);
      final tp = TextPainter(
        text: TextSpan(
          text: p.gate.label,
          style: const TextStyle(
            color: _text,
            fontSize: 9,
            fontFamily: 'IBMPlexMono',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos + const Offset(5, -6));
    }

    // Axis title
    final xLabel = TextPainter(
      text: TextSpan(
        text: '${val.measureKey} (x) vs log₁₀(rate/hr + 1) (y)',
        style: const TextStyle(color: _muted, fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    xLabel.paint(
      canvas,
      Offset(plot.center.dx - xLabel.width / 2, plot.bottom + 5),
    );
  }

  @override
  bool shouldRepaint(covariant _ScatterPainter oldDelegate) =>
      oldDelegate.val != val;
}
