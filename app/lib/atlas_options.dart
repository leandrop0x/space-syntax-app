import 'package:flutter/material.dart';
import 'atlas_data.dart' show atlasMeasures;
import 'atlas_pdf.dart'
    show
        atlasPageCount,
        atlasEstimatedBytes,
        atlasForegroundOffWords,
        ForegroundSetting;
import 'frames.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _warn = Color(0xFFE0A33E);

/// One selectable view/extent for the Atlas PDF: either the full study area
/// ([frame] == null) or a frozen / zoomed view ([frame] != null).
class AtlasViewOption {
  final String id;
  final String label;
  final StudyFrame? frame;
  final int segments;
  const AtlasViewOption(this.id, this.label, this.frame, this.segments);
}

/// What the analyst wants in the atlas.
class AtlasChoice {
  final List<String> measures;
  final List<String> radii;
  final bool foreground;

  /// Only the foreground pages (with the cover and cleaning pages): no
  /// measure-by-radius maps. Implies [foreground].
  final bool foregroundOnly;

  /// Null = full study area; non-null = frozen/zoomed view for every map page.
  final StudyFrame? frame;
  const AtlasChoice(this.measures, this.radii, this.foreground,
      {this.foregroundOnly = false, this.frame});
}

/// Above this the atlas stops being a document and becomes a problem.
///
/// package:pdf assembles the whole file in one buffer, and that buffer grows
/// by a flat 64 KB at a time — every growth copies everything written so far
/// (PdfStream._ensureCapacity, pdf 3.12.0). Cost is therefore QUADRATIC in
/// the finished size: a 120 MB atlas copies about 120 GB and takes seconds; a
/// 636 MB one copies about 3 TB and leaves a fresh 636 MB of garbage behind
/// every 64 KB written, which the collector cannot keep up with. That is what
/// downtown LA at 10 km did — 307,337 segments across five measures and
/// eleven radii, 636 MB, 48 GB of memory, force-quit (2026-09-05).
///
/// Measured on that same study: the default selection below (NACH and NAIN at
/// all eleven radii, 25 pages) builds 109 MB in 56 s at a 2.2 GB peak. Past
/// the ceiling a phone has no chance and a laptop grinds, so the atlas is
/// taken in two passes instead — different measures, same study, two files.
const _budget = 120 * 1000 * 1000;
const _ceiling = 250 * 1000 * 1000;

/// A sane starting selection: everything, trimmed until it fits the budget.
/// Small studies get the full atlas as before; only the large ones arrive
/// pre-trimmed, and the analyst can always tick the rest back on.
AtlasChoice defaultAtlasChoice(List<String> radii, int segments,
    {bool withForeground = true}) {
  int cost(int m, int r, bool f) => atlasEstimatedBytes(segments, m, r, f);
  if (cost(5, radii.length, withForeground) <= _budget) {
    return AtlasChoice(List.of(atlasMeasures), List.of(radii), withForeground);
  }
  // the two normalised measures are what an atlas is usually read for
  const core = ['NACH', 'NAIN'];
  if (cost(2, radii.length, withForeground) <= _budget) {
    return AtlasChoice(core, List.of(radii), withForeground);
  }
  if (cost(2, radii.length, false) <= _budget) {
    return AtlasChoice(core, List.of(radii), false);
  }
  // still too much: keep a spread — the smallest, the largest, and n
  final spread = <String>{
    radii.first,
    if (radii.length > 2) radii[radii.length ~/ 2],
    radii.last,
  }.toList();
  return AtlasChoice(core, spread, false);
}

String _size(int bytes) => bytes >= 1000 * 1000 * 1000
    ? '${(bytes / 1e9).toStringAsFixed(1)} GB'
    : '${(bytes / 1e6).round()} MB';

/// Ask what goes in the atlas, showing what it will cost. Returns null if the
/// analyst backs out.
Future<AtlasChoice?> chooseAtlas(
  BuildContext context, {
  required List<String> radii,
  required int segments,
  // the results screen's Foreground filter, when it is on; null = filter off:
  // the atlas then has no foreground pages
  ForegroundSetting? foregroundSetting,
  List<AtlasViewOption> views = const [],
  String? initialViewId,
}) {
  final fgSetting = foregroundSetting;
  var selectedViewId = initialViewId ?? (views.isEmpty ? null : views.first.id);
  AtlasViewOption? currentView() {
    if (views.isEmpty) return null;
    for (final v in views) {
      if (v.id == selectedViewId) return v;
    }
    return views.first;
  }

  final startSegments = currentView()?.segments ?? segments;
  var choice =
      defaultAtlasChoice(radii, startSegments, withForeground: fgSetting != null);
  var measures = List.of(choice.measures);
  var picked = List.of(choice.radii);
  var foreground = choice.foreground;
  var foregroundOnly = false;

  return showModalBottomSheet<AtlasChoice>(
    context: context,
    backgroundColor: _bg,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (sheetCtx) => StatefulBuilder(builder: (sheetCtx, setSheet) {
      final activeView = currentView();
      final activeSegments = activeView?.segments ?? segments;
      final everyRadius = fgSetting?.everyRadius ?? false;
      final pages = atlasPageCount(measures.length, picked.length, foreground,
          foregroundOnly: foregroundOnly, everyRadius: everyRadius);
      final bytes = atlasEstimatedBytes(
          activeSegments, measures.length, picked.length, foreground,
          foregroundOnly: foregroundOnly, everyRadius: everyRadius);
      final heavy = bytes > _budget * 2;
      final tooBig = bytes > _ceiling;
      final empty = (measures.isEmpty && !foregroundOnly) || picked.isEmpty;

      Widget chip(String label, bool on, VoidCallback tap, {Key? key}) {
        final pill = InkWell(
          key: key,
          onTap: tap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 280),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: on ? _text : _surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: on ? _text : _border),
            ),
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: on ? _bg : _dim)),
          ),
        );
        return label.length > 26 ? Tooltip(message: label, child: pill) : pill;
      }

      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 34,
                height: 4,
                decoration: BoxDecoration(
                    color: _border, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 14),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('Atlas contents',
                  style: TextStyle(
                      color: _text, fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                  activeView?.frame == null
                      ? 'One A4 map per measure per radius, over ${_thousands(activeSegments)} segments'
                      : 'Framed on "${activeView!.frame!.name}" (${_thousands(activeSegments)} visible segments; values from full study)',
                  style: const TextStyle(color: _dim, fontSize: 12)),
            ),
            if (views.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('VIEW',
                      style: TextStyle(
                          color: _dim, fontSize: 10, letterSpacing: 1.1))),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(spacing: 7, runSpacing: 7, children: [
                  for (final v in views)
                    chip(
                      v.label,
                      activeView?.id == v.id,
                      () => setSheet(() => selectedViewId = v.id),
                      key: ValueKey('atlas-view-${v.id}'),
                    ),
                ]),
              ),
            ],
            const SizedBox(height: 16),
            const Align(
                alignment: Alignment.centerLeft,
                child: Text('MEASURES',
                    style: TextStyle(
                        color: _dim, fontSize: 10, letterSpacing: 1.1))),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(spacing: 7, runSpacing: 7, children: [
                for (final m in atlasMeasures)
                  chip(m, measures.contains(m), () {
                    setSheet(() =>
                        measures.contains(m) ? measures.remove(m) : measures.add(m));
                  }),
              ]),
            ),
            const SizedBox(height: 16),
            const Align(
                alignment: Alignment.centerLeft,
                child: Text('RADII',
                    style: TextStyle(
                        color: _dim, fontSize: 10, letterSpacing: 1.1))),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(spacing: 7, runSpacing: 7, children: [
                for (final r in radii)
                  chip(r == 'n' ? 'Rn' : 'R$r', picked.contains(r), () {
                    setSheet(
                        () => picked.contains(r) ? picked.remove(r) : picked.add(r));
                  }),
              ]),
            ),
            const SizedBox(height: 8),
            if (fgSetting == null)
              // filter off: there are no foreground pages to add, and nothing
              // to take alone — said once, on the greyed switch
              SwitchListTile(
                key: const ValueKey('atlas-foreground-only'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: false,
                onChanged: null,
                title: const Text('Foreground only',
                    style: TextStyle(color: _dim, fontSize: 13)),
                subtitle: const Text(atlasForegroundOffWords,
                    key: ValueKey('atlas-foreground-words'),
                    style: TextStyle(color: _dim, fontSize: 11)),
              )
            else ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: foreground,
                activeThumbColor: _text,
                onChanged: (v) => setSheet(() {
                  foreground = v;
                  if (!v) foregroundOnly = false;
                }),
                title: const Text('Foreground network',
                    style: TextStyle(color: _text, fontSize: 13)),
                subtitle: Text(
                    fgSetting.everyRadius
                        ? 'One page per radius, each showing the streets that clear the value at every radius'
                        : 'One page per radius, plus the streets high at every radius',
                    style: const TextStyle(color: _dim, fontSize: 11)),
              ),
              if (foreground) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(fgSetting.sheetWords,
                      key: const ValueKey('atlas-foreground-words'),
                      style: const TextStyle(color: _dim, fontSize: 11.5)),
                ),
                SwitchListTile(
                  key: const ValueKey('atlas-foreground-only'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: foregroundOnly,
                  activeThumbColor: _text,
                  onChanged: (v) => setSheet(() => foregroundOnly = v),
                  title: const Text('Foreground only',
                      style: TextStyle(color: _text, fontSize: 13)),
                  subtitle: const Text(
                      'The cover and the foreground pages, without the maps for each measure and radius',
                      style: TextStyle(color: _dim, fontSize: 11)),
                ),
              ],
            ],
            const Divider(color: _border, height: 22),
            if (tooBig) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '$pages pages, about ${_size(bytes)} — too large to build in one file. '
                  'Choose fewer measures and export the rest in a second pass.',
                  style: const TextStyle(color: _warn, fontSize: 12, height: 1.35),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(children: [
              Expanded(
                child: Text(
                  empty
                      ? 'Pick at least one measure and one radius'
                      : tooBig
                          ? 'Reduce selection below ${_size(_ceiling)}'
                          : '$pages pages · ~${_size(bytes)}'
                              '${heavy ? ' · large file' : ''}',
                  style: TextStyle(
                      color: empty || heavy || tooBig ? _warn : _dim,
                      fontSize: 12),
                ),
              ),
              const SizedBox(width: 10),
              TextButton(
                onPressed: () => Navigator.pop(sheetCtx),
                child: const Text('Cancel', style: TextStyle(color: _dim)),
              ),
              const SizedBox(width: 4),
              FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: _text, foregroundColor: _bg),
                onPressed: empty || tooBig
                    ? null
                    : () => Navigator.pop(
                        sheetCtx,
                        AtlasChoice(
                          List.of(measures),
                          List.of(picked),
                          foreground,
                          foregroundOnly: foregroundOnly,
                          frame: activeView?.frame,
                        )),
                child: const Text('Build',
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ]),
          ]),
        ),
      );
    }),
  );
}

String _thousands(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}
