// NAIN follows the paper (owner's ruling, 24 Sep 2026, P31 — superseding the
// ruling of 21 Aug): NAIN = (NC + 2)^1.2 / TD, Hillier & Yang, JOSS 3(2)
// 2012, Appendix 2, equation (3). A segment with TD <= 0 has no value.
//
// Studies computed before this carry NC^1.2 / (TD + 2) — the QGIS Space
// Syntax Toolkit's convention, the app's NAIN up to build 40. Every finished
// study stores NC and TD for every segment and radius, so its NAIN is
// recomputed from those, with no engine re-run, the first time it is opened
// (ensurePaperNain). The result equals a fresh engine run bit for bit:
// stored TD is rounded to six decimals, but the engine's TD is always a whole
// number of 1/256 steps (tulip 1024: 513 angular bins, depth scale 256), so
// the stored value snaps back to the exact one (snapTotalDepth).

import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'radii_merge.dart' show writeMergedStudy;
import 'results_bin_io.dart';
import 'study_store.dart';

/// What meta.json's `nain_formula` says for a study computed with the
/// paper's formula. Absent means [nainFormulaToolkit].
const nainFormulaPaper = '(NC+2)^1.2/TD';
const nainFormulaToolkit = 'NC^1.2/(TD+2)';

/// How the formula is named to a reader: the legend, the atlas, REPRODUCE.txt.
const nainFormulaLabel = 'NAIN = (NC + 2)^1.2 / TD';
const nainSourceLabel = 'Hillier & Yang (2012), JOSS 3(2), Appendix 2, eq. 3';

/// The paper's NAIN; NaN (no value) where TD <= 0 — as ss-core's nain().
double nainPaper(double nc, double td) =>
    td <= 0 ? double.nan : math.pow(nc + 2, 1.2).toDouble() / td;

/// The engine's depth scale at tulip 1024: TD is k / 256 for a whole k.
const _depthScale = 256.0;

/// A stored (six-decimal) TD back to the engine's exact value. The rounding
/// is at most 5e-7, far inside half a step (1/512).
double snapTotalDepth(double stored) =>
    (stored * _depthScale).roundToDouble() / _depthScale;

/// The NAIN formula a study's numbers were computed with.
String studyNainFormula(Map<String, dynamic> meta) =>
    (meta['nain_formula'] as String?) ?? nainFormulaToolkit;

/// Rewrite a study's NAIN with the paper's formula from its stored NC and TD
/// — results.bin and engine_out.json, through the same writer Add radii
/// uses — and stamp meta.json. True when something was rewritten. No engine
/// run. Synchronous and heavy on a big study: see [ensurePaperNain].
bool updateStudyNainSync(String studyDir) {
  final meta = readStudyMeta(studyDir);
  if (meta == null || studyNainFormula(meta) == nainFormulaPaper) return false;
  final binFile = File('$studyDir/results.bin');
  final payload = File('$studyDir/engine_out.json');
  if (!binFile.existsSync() || !payload.existsSync()) {
    // nothing computed yet (a pin from another device, an unfinished run):
    // the next run writes the paper's NAIN itself
    if (!payload.existsSync()) {
      updateStudyMeta(studyDir, {'nain_formula': nainFormulaPaper});
    }
    return false;
  }
  final bin = readResultsBinRaw(binFile.readAsBytesSync());
  for (final s in bin.segments) {
    for (final row in s.byRadius.values) {
      // row: NACH, NAIN, CH, TD, NC
      row[1] = nainPaper(row[4], snapTotalDepth(row[3]));
    }
  }
  // both files, as Add radii writes them: results.bin and engine_out.json
  writeMergedStudy(studyDir, bin, readEngineOutHeader(payload.path));
  updateStudyMeta(studyDir, {
    'nain_formula': nainFormulaPaper,
    'nain_updated_from': nainFormulaToolkit,
  });
  return true;
}

/// [updateStudyNainSync] off the UI thread, then the study's sidecars
/// (atlas.bin, the thumbnail) rebuilt from the new payload by the caller's
/// [rebuildSidecars]. Top-level on purpose (HANDOFF §4.3).
Future<bool> ensurePaperNain(
  String studyDir, {
  Future<void> Function(String dir)? rebuildSidecars,
}) async {
  final meta = readStudyMeta(studyDir);
  if (meta == null || studyNainFormula(meta) == nainFormulaPaper) return false;
  final changed = await _updateBg(studyDir);
  if (changed && rebuildSidecars != null) await rebuildSidecars(studyDir);
  return changed;
}

Future<bool> _updateBg(String studyDir) =>
    Isolate.run(() => updateStudyNainSync(studyDir));
