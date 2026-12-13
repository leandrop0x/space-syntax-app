// P26: "Analyse this region — walkable, up to 2 km". The analyst chooses the
// radii (2 km at most; walkable runs without Rn), and sees how big the run is
// before it starts — counted from the region's own cells, the same way the
// pin screen counts a study's map.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../device_budget.dart';
import '../regions.dart';
import '../study_store.dart';

const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _green = Color(0xFF7BE38B);

/// The radii a region study may choose from: the pin screen's, up to 2 km.
const regionStudyRadii = [400.0, 800.0, 1200.0, 1500.0, 2000.0];
const _defaultRadii = [400.0, 800.0, 1200.0, 2000.0];

class RegionStudyDialog extends StatefulWidget {
  final Region region;
  final String docs;

  /// A region study of this region is already on the device: running again
  /// replaces its results.
  final bool alreadyStudied;
  final bool initialSplitCurvedRoads;
  final ValueChanged<bool>? onSplitCurvedRoadsChanged;

  /// How the run is sized; tests pass their own.
  final Future<int> Function()? countSegments;
  final Future<DeviceBudget> Function()? readBudget;

  const RegionStudyDialog({
    super.key,
    required this.region,
    required this.docs,
    this.alreadyStudied = false,
    this.initialSplitCurvedRoads = false,
    this.onSplitCurvedRoadsChanged,
    this.countSegments,
    this.readBudget,
  });

  @override
  State<RegionStudyDialog> createState() => _RegionStudyDialogState();
}

class _RegionStudyDialogState extends State<RegionStudyDialog> {
  final Set<double> _radii = {..._defaultRadii};
  late bool _splitCurvedRoads = widget.initialSplitCurvedRoads;
  int? _segments;
  DeviceBudget? _budget;

  @override
  void initState() {
    super.initState();
    final r = widget.region;
    (widget.countSegments ??
            () => regionSegmentsBg(widget.docs, (
              south: r.south,
              west: r.west,
              north: r.north,
              east: r.east,
            )))()
        .then((n) {
          if (mounted) setState(() => _segments = n);
        })
        .catchError((_) {});
    (widget.readBudget ?? DeviceBudget.read)()
        .then((b) {
          if (mounted) setState(() => _budget = b);
        })
        .catchError((_) {});
  }

  List<double> get _chosen => regionStudyRadii.where(_radii.contains).toList();

  String _label(double r) => r >= 1000
      ? '${(r / 1000).toStringAsFixed(r % 1000 == 0 ? 0 : 1)} km'
      : '${r.toInt()} m';

  @override
  Widget build(BuildContext context) {
    final chosen = _chosen;
    final rmax = chosen.isEmpty ? 0.0 : chosen.reduce(math.max);
    final est = _segments != null && _budget != null && chosen.isNotEmpty
        ? assessStudy(
            segments: _segments!,
            radii: chosen.length,
            budget: _budget!,
            includeRn: false,
            rmaxM: rmax,
          )
        : null;
    final streetsLabel = _segments == null
        ? null
        : _segments! >= 1000
            ? '~${(_segments! / 1000).toStringAsFixed(_segments! >= 10000 ? 0 : 1)}k streets'
            : '$_segments streets';
    return AlertDialog(
      backgroundColor: _surface,
      title: Row(children: [
        Expanded(
          child: Text(
            'Analyse ${widget.region.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _text, fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: _green.withValues(alpha: 0.14),
            border: Border.all(color: _green.withValues(alpha: 0.55)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: const Text(
            'WALKABLE',
            style: TextStyle(
              fontSize: 9.5,
              letterSpacing: 1.0,
              color: _green,
              fontFamily: 'IBMPlexMono',
            ),
          ),
        ),
      ]),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                chosen.isEmpty
                    ? 'Analyses walkable streets & plazas across the full region (up to 2 km, no Rn).'
                    : 'Analyses walkable streets & plazas across the full region. '
                      'Streets within ${_label(rmax)} of the region\'s edge are faded (partial catchment).',
                key: const ValueKey('region-band-note'),
                style: const TextStyle(color: _dim, fontSize: 12.5, height: 1.4),
              ),
              const SizedBox(height: 14),
              const Text(
                'RADII',
                style: TextStyle(
                  fontSize: 10.5,
                  letterSpacing: 1.2,
                  color: _dim,
                  fontFamily: 'IBMPlexMono',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in regionStudyRadii)
                    FilterChip(
                      key: ValueKey('region-radius-${r.toInt()}'),
                      label: Text(_label(r)),
                      showCheckmark: false,
                      selected: _radii.contains(r),
                      onSelected: (on) =>
                          setState(() => on ? _radii.add(r) : _radii.remove(r)),
                      backgroundColor: _surface,
                      selectedColor: const Color(0xFF263241),
                      side: BorderSide(
                        color: _radii.contains(r)
                            ? const Color(0xFF3FB3C6)
                            : _border,
                      ),
                      labelStyle: TextStyle(
                        color: _radii.contains(r) ? _text : _dim,
                        fontWeight: _radii.contains(r)
                            ? FontWeight.w600
                            : FontWeight.normal,
                        fontSize: 13,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF10141A),
                  border: Border.all(
                    color: _splitCurvedRoads
                        ? const Color(0xFF3FB3C6).withValues(alpha: 0.65)
                        : _border,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    final next = !_splitCurvedRoads;
                    setState(() => _splitCurvedRoads = next);
                    widget.onSplitCurvedRoadsChanged?.call(next);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                splitCurvedRoadsWords,
                                style: TextStyle(
                                  color: _text,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  height: 1.25,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: _splitCurvedRoads
                                    ? const Color(0xFF3FB3C6)
                                        .withValues(alpha: 0.16)
                                    : const Color(0xFF232A33),
                                border: Border.all(
                                  color: _splitCurvedRoads
                                      ? const Color(0xFF3FB3C6)
                                          .withValues(alpha: 0.7)
                                      : const Color(0xFF3A4552),
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _splitCurvedRoads ? 'ON' : 'OFF',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                  fontFamily: 'IBMPlexMono',
                                  color: _splitCurvedRoads
                                      ? const Color(0xFF3FB3C6)
                                      : _dim,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Switch(
                              key: const ValueKey('region-split-curves'),
                              value: _splitCurvedRoads,
                              onChanged: (next) {
                                setState(() => _splitCurvedRoads = next);
                                widget.onSplitCurvedRoadsChanged?.call(next);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          splitCurvedRoadsSubtext,
                          style: TextStyle(
                            color: _dim,
                            fontSize: 11,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _splitCurvedRoads
                              ? 'Current: ON — bends split at 1.5 m (depthmapX style)'
                              : 'Current: OFF — curved roads stay continuous (default)',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: _splitCurvedRoads
                                ? const Color(0xFF3FB3C6)
                                : const Color(0xFFB8C2CE),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF10141A),
                  border: Border.all(color: _border),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _segments == null
                                ? 'Counting the region\'s streets…'
                                : est == null
                                    ? 'About $_segments streets'
                                    : est.headline,
                            key: const ValueKey('region-estimate'),
                            style: const TextStyle(
                              color: _text,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (_segments != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              est == null
                                  ? '$streetsLabel · ${chosen.length} radii'
                                  : '$streetsLabel · ${chosen.length} radii · '
                                    '~${(est.peakBytes / 1e6).round()} MB peak',
                              style: const TextStyle(
                                color: _dim,
                                fontSize: 11.5,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Tooltip(
                      key: const ValueKey('region-cleaning-note'),
                      message:
                          '${est == null ? '' : '${est.detail}\n\n'}'
                          'Network cleanup takes seconds; live pace updates once analysis starts.',
                      child: const Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: Icon(Icons.info_outline, size: 17, color: _dim),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.alreadyStudied) ...[
                const SizedBox(height: 10),
                const Text(
                  'Running again replaces this region\'s saved results on this device.',
                  style: TextStyle(
                    color: Color(0xFFE8A28A),
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel', style: TextStyle(color: _dim)),
        ),
        FilledButton(
          key: const ValueKey('region-analyse'),
          style: FilledButton.styleFrom(
            backgroundColor: _text,
            foregroundColor: const Color(0xFF10141A),
          ),
          onPressed: chosen.isEmpty
              ? null
              : () => Navigator.pop(context, chosen),
          child: const Text(
            'Analyse',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
