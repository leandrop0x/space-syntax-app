// P26: walkable runs use radii of 2 km or less, without Rn. A study saved
// before that has more; a recompute of it (or a walkable sibling of a
// vehicular study with larger radii) leaves those columns out. This says so
// plainly before anything runs — the results screen's and the Library's
// Re-run… sheets both ask through here.

import 'package:flutter/material.dart';

import '../rerun.dart' show walkableCapDrops;
import '../study_store.dart' show walkableAreaLine, walkableMaxRadiusM;

const _surface = Color(0xFF161B22);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

/// True when the cap leaves nothing out, or the analyst chose to go ahead.
/// [radii] are the study's finite radii, [hasRn] whether its results have
/// Rn, [graphVariant] the network the run will use. [sibling] is a Run as
/// walkable (a new study; this one untouched) rather than a recompute.
Future<bool> confirmWalkableCap(
  BuildContext context, {
  required List<double> radii,
  required bool hasRn,
  required String graphVariant,
  required bool sibling,
  double? studyM,
  bool customStudyM = false,
}) async {
  final drops = walkableCapDrops(
    radii: radii,
    hasRn: hasRn,
    graphVariant: graphVariant,
  );
  // P32: a walkable pin study covers its largest radius, not the area it was
  // carried from, unless this study's own custom study area was explicitly
  // chosen on the pin screen (in which case Recompute preserves it).
  final areaLine =
      graphVariant == 'pedestrian' && studyM != null && (sibling || !customStudyM)
          ? walkableAreaLine(
              studyM,
              radii,
              sibling ? 'the vehicular study covers' : 'currently covers',
            )
          : null;
  if (drops.isEmpty && areaLine == null) return true;
  final keeps = [
    for (final r in radii)
      if (r <= walkableMaxRadiusM) 'R${r.round()}',
  ];
  final extra = areaLine == null ? '' : '\n\n$areaLine';
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('walkable-cap-dialog'),
      backgroundColor: _surface,
      title: Text(
        keeps.isEmpty
            ? 'Nothing to run'
            : drops.isEmpty
            ? 'The walkable study covers less'
            : 'Walkable runs stop at 2 km',
        style: const TextStyle(color: _text, fontSize: 17, fontWeight: FontWeight.w600),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Text(
          keeps.isEmpty
              ? 'Walkable studies use radii of 2 km or less, and this study has none.'
              : drops.isEmpty
              ? '${areaLine!}${sibling ? ' This study is not changed.' : ' The results this study has now are replaced.'}'
              : sibling
              ? 'The walkable study will have ${keeps.join(', ')} only. '
                    '${drops.join(' and ')} will not be computed: walkable networks '
                    'use radii up to 2 km, without Rn. This study is not changed.$extra'
              : 'Recomputing will keep ${keeps.join(', ')} and drop '
                    '${drops.join(' and ')}: walkable networks now use radii up to '
                    '2 km, without Rn. The results this study has now are replaced.$extra',
          style: const TextStyle(color: _dim, fontSize: 13.5, height: 1.4),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel', style: TextStyle(color: _dim)),
        ),
        if (keeps.isNotEmpty)
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _text,
              foregroundColor: const Color(0xFF10141A),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              sibling ? 'Run it' : 'Recompute',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
      ],
    ),
  );
  return go == true;
}
