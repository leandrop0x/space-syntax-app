// P29: the tutorial's state — which card is up, the street the analyst
// guessed on card 1, and how it ends. The cards are data (cards.dart); the
// guided layer that shows them sits on the real results screen
// (overlay.dart), pointing at the real controls.

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../atlas_data.dart' show quantileClassCount;
import '../cloud_sync.dart' show CloudSync, localStudy;
import '../models.dart';
import '../study_store.dart';
import 'cards.dart';
import 'samples.dart';

/// The flag today's one-screen onboarding already writes: once it exists the
/// tutorial never opens by itself again (re-openable from Credits).
File onboardedFlag(String docs) => File('$docs/onboarded');

void markOnboarded(String docs) {
  try {
    onboardedFlag(docs).writeAsStringSync('1');
  } catch (_) {}
}

/// Card 7's streets: in-study segments in the TOP colour class of both NACH
/// and NAIN at [radius], classified by the legend's own quantile code — the
/// same classes the printed atlas draws ([StudyResults.quantileClasses] is
/// [AtlasData]'s rule; test/tutorial_test.dart holds the two together).
List<bool> highInBoth(StudyResults res, String radius) {
  const top = quantileClassCount - 1;
  final ch = res.quantileClasses('NACH_R$radius');
  final ni = res.quantileClasses('NAIN_R$radius');
  return [
    for (var i = 0; i < res.segments.length; i++)
      res.segments[i].inStudy &&
          (res.segments[i].values['NACH_R$radius']?.isFinite ?? false) &&
          (res.segments[i].values['NAIN_R$radius']?.isFinite ?? false) &&
          ch[i] == top &&
          ni[i] == top,
  ];
}

/// How the tutorial's study came to be — which decides what *Delete it* may do.
enum TutorialStudyKind {
  /// made by the tutorial at the analyst's location: held off iCloud until
  /// kept, deletable
  made,

  /// a bundled sample: never synced, deletable
  sample,

  /// the analyst already had a walkable study at this very spot: the
  /// tutorial reads it and never deletes or changes it
  existing,
}

class TutorialController extends ChangeNotifier {
  final TutorialDeck deck;
  final String docs;
  final String studyId;
  final TutorialStudyKind kind;

  TutorialController({
    required this.deck,
    required this.docs,
    required this.studyId,
    required this.kind,
  });

  int _i = 0;
  bool _extra = false;
  int _extraI = 0;
  bool _done = false;

  /// Index into the study's segments of the street tapped on card 1.
  int? guess;

  /// Where on the main path (0-based), or -1 on an optional card.
  int get index => _extra ? -1 : _i;
  bool get onOptional => _extra;
  bool get done => _done;

  TutorialCard get card => _extra ? deck.optional[_extraI] : deck.path[_i];
  bool get isFirst => !_extra && _i == 0;
  bool get isLast => !_extra && _i == deck.path.length - 1;
  bool get hasMore => deck.optional.isNotEmpty;

  /// "3 of 10": the welcome card is card 0, so the path counts from 1.
  String get progress =>
      _extra ? 'One more idea' : '${_i + 1} of ${deck.path.length}';

  bool get canDelete => kind != TutorialStudyKind.existing;

  void next() {
    if (_extra) {
      if (_extraI < deck.optional.length - 1) {
        _extraI++;
      } else {
        _extra = false; // back to the last card and its choices
      }
    } else if (_i < deck.path.length - 1) {
      _i++;
    }
    notifyListeners();
  }

  void back() {
    if (_extra) {
      if (_extraI > 0) {
        _extraI--;
      } else {
        _extra = false;
      }
    } else if (_i > 0) {
      _i--;
    }
    notifyListeners();
  }

  /// "One more idea", offered on the last card.
  void more() {
    if (deck.optional.isEmpty) return;
    _extra = true;
    _extraI = 0;
    notifyListeners();
  }

  void setGuess(int? segmentIndex) {
    if (segmentIndex == guess) return;
    guess = segmentIndex;
    notifyListeners();
  }

  /// Skip, from any card: the study stays in the Library as it is, released
  /// to sync like any study the analyst keeps, and the tutorial is over.
  void skip() => _finish(keep: true);

  /// *Keep this study* / *Drop your own pin*: the study stays.
  void keep() => _finish(keep: true);

  /// *Delete it*: a tutorial-made study or a sample is removed; a study the
  /// analyst already had is never touched ([canDelete] hides the choice).
  void delete() => _finish(keep: false);

  void _finish({required bool keep}) {
    if (_done) return;
    _done = true;
    markOnboarded(docs);
    final dir = '$docs/studies/$studyId';
    switch (kind) {
      case TutorialStudyKind.made:
        if (keep) {
          releaseTutorialHold(docs, studyId);
        } else if (Directory(dir).existsSync()) {
          Directory(dir).deleteSync(recursive: true);
        }
      case TutorialStudyKind.sample:
        if (!keep) deleteSample(docs, studyId);
      case TutorialStudyKind.existing:
        break;
    }
    notifyListeners();
  }
}

/// Is this a tutorial-made study the analyst has not kept yet? (The app was
/// closed mid-tutorial: the Library offers the tutorial's two endings.)
bool isHeldTutorialStudy(Map<String, dynamic> meta) =>
    meta[tutorialHoldKey] == true;

/// *Delete it*, from the Library, for a held tutorial study — and only for
/// one: a study without the hold is never removed here. Never synced, so
/// there is nothing in iCloud to remove.
bool deleteHeldTutorialStudy(String docs, String studyId) {
  final dir = Directory('$docs/studies/$studyId');
  final meta = readStudyMeta(dir.path);
  if (meta == null || !isHeldTutorialStudy(meta)) return false;
  dir.deleteSync(recursive: true);
  return true;
}

/// A tutorial-made study, kept: it becomes an ordinary study and syncs as one.
void releaseTutorialHold(String docs, String studyId) {
  final dir = '$docs/studies/$studyId';
  if (readStudyMeta(dir)?[tutorialHoldKey] != true) return;
  updateStudyMeta(
    dir,
    {'updated': DateTime.now().toUtc().toIso8601String()},
    remove: const [tutorialHoldKey],
  );
  final mine = localStudy(docs, studyId);
  if (mine != null) CloudSync.push(mine);
}
