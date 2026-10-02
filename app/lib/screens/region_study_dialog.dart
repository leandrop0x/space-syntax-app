// P26: "Analyse this region — walkable, up to 2 km". The analyst chooses the
// radii (2 km at most; walkable runs without Rn), and sees how big the run is
// before it starts — counted from the region's own cells, the same way the
// pin screen counts a study's map.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../device_budget.dart';
import '../regions.dart';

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

  /// How the run is sized; tests pass their own.
  final Future<int> Function()? countSegments;
  final Future<DeviceBudget> Function()? readBudget;

  const RegionStudyDialog({
    super.key,
    required this.region,
    required this.docs,
    this.alreadyStudied = false,
    this.countSegments,
    this.readBudget,
  });

  @override
  State<RegionStudyDialog> createState() => _RegionStudyDialogState();
}

class _RegionStudyDialogState extends State<RegionStudyDialog> {
  final Set<double> _radii = {..._defaultRadii};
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
          )
        : null;
    return AlertDialog(
      backgroundColor: _surface,
      title: Text(
        'Analyse ${widget.region.name}',
        style: const TextStyle(color: _text, fontSize: 17),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Walkable network, every street in the region, radii up to 2 km '
              '(no Rn). You can pan the whole region afterwards.',
              style: TextStyle(color: _dim, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in regionStudyRadii)
                  FilterChip(
                    key: ValueKey('region-radius-${r.toInt()}'),
                    label: Text(_label(r)),
                    selected: _radii.contains(r),
                    onSelected: (on) =>
                        setState(() => on ? _radii.add(r) : _radii.remove(r)),
                    backgroundColor: _surface,
                    selectedColor: const Color(0xFF263241),
                    side: const BorderSide(color: _border),
                    labelStyle: const TextStyle(color: _text, fontSize: 13),
                    checkmarkColor: _green,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (chosen.isNotEmpty)
              Text(
                'Streets within ${_label(rmax)} of the region\'s edge are shown '
                'faded: part of their catchment lies beyond the map.',
                key: const ValueKey('region-band-note'),
                style: const TextStyle(
                  color: _dim,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            const SizedBox(height: 10),
            Text(
              _segments == null
                  ? 'Counting the region\'s streets…'
                  : est == null
                  ? 'About $_segments streets.'
                  : '${est.headline}. ${est.detail}',
              key: const ValueKey('region-estimate'),
              style: const TextStyle(color: _text, fontSize: 12.5, height: 1.4),
            ),
            const SizedBox(height: 10),
            // Step 3b, updated for P30 (build 43): the estimate above is the
            // analysis. Preparing a whole region's network used to be most of
            // a large run (about 11 minutes on the owner's Paris region); P30
            // made it seconds. What was measured: the Paris region (about
            // 220,000 streets, walkable) took about 4 minutes for the whole
            // run on a Mac mini at background priority. A phone has not been
            // measured, so this says so rather than guessing.
            const Text(
              'Preparing the network now takes seconds, even on a large region. '
              'The Paris region (about 220,000 streets, walkable) took about '
              '4 minutes for the whole run on a Mac. A phone is slower, and has '
              'not been measured.',
              key: ValueKey('region-cleaning-note'),
              style: TextStyle(color: Color(0xFFE8A28A), fontSize: 12.5, height: 1.4),
            ),
            if (widget.alreadyStudied) ...[
              const SizedBox(height: 10),
              const Text(
                'This region already has a study on this device. Running it '
                'again replaces its results.',
                style: TextStyle(
                  color: Color(0xFFE8A28A),
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel', style: TextStyle(color: _dim)),
        ),
        TextButton(
          key: const ValueKey('region-analyse'),
          onPressed: chosen.isEmpty
              ? null
              : () => Navigator.pop(context, chosen),
          child: const Text('Analyse', style: TextStyle(color: _text)),
        ),
      ],
    );
  }
}
