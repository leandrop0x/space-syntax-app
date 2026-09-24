// P29: the tutorial's two bundled sample studies — the path for anyone who
// declines location, is offline, or whose map download fails. Each is a
// finished walkable study (study 800 m, R400 + R800, no Rn) made headless by
// the app's own pipeline (app/tool/samples/make_samples_test.dart) and
// shipped as a study transfer in app/assets/samples/.
//
// Where a sample lives: `studies/sample_<slug>_ped`, never the folder its pin
// would give (`14.5908_120.9762_ped`) — the analyst may have a walkable study
// of their own at that very pin, and a sample must never land on it. The
// `sample_` prefix cannot collide with a pin study (a number first) or a
// region study (`region_`).
//
// Sync: a sample never goes to iCloud, kept or not — every device carries it
// bundled, so there is nothing to carry. A kept sample simply stays in this
// device's Library.

import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

import '../study_store.dart' show sampleStudyPrefix;
import '../transfer.dart' show importSampleStudy;

/// The map a sample was computed on, inside its folder, so the depth tool can
/// rebuild the network offline (the shared map cache belongs to the
/// analyst's own last study and is never touched).
const sampleMapFile = 'sample_map.json';

/// What a sample is and where its data came from.
const sampleInfoFile = 'sample.json';

const osmAttribution = 'Map data (c) OpenStreetMap contributors, ODbL';

class TutorialSample {
  final String slug, name, place;
  final double lat, lon;
  const TutorialSample(this.slug, this.name, this.place, this.lat, this.lon);

  String get asset => 'assets/samples/$slug.zip';
  String get studyId => sampleStudyId(slug);
}

/// The owner's ruling (P29): Intramuros and Barcelona's Ciutat Vella.
const tutorialSamples = [
  TutorialSample(
    'intramuros',
    'Intramuros (sample)',
    'the walled city of Manila',
    14.5908,
    120.9762,
  ),
  TutorialSample(
    'ciutat_vella',
    'Ciutat Vella (sample)',
    'Barcelona\'s old town, from Plaça de Sant Jaume',
    41.3826,
    2.1771,
  ),
];

String sampleStudyId(String slug) => '$sampleStudyPrefix${slug}_ped';

bool isSampleStudyId(String id) => id.startsWith(sampleStudyPrefix);

/// Install [s] into [docs] if it is not there yet, and return its study id.
/// Never overwrites: an installed sample (kept from an earlier tutorial) is
/// reused as it is. [load] reads the zip — the asset bundle in the app, a
/// file in tests.
Future<String> installSample(
  String docs,
  TutorialSample s, {
  Future<List<int>> Function(String asset)? load,
}) async {
  final dir = Directory('$docs/studies/${s.studyId}');
  if (File('${dir.path}/engine_out.json').existsSync()) return s.studyId;
  final bytes = load != null
      ? await load(s.asset)
      : (await rootBundle.load(s.asset)).buffer.asUint8List();
  if (!importSampleStudy(docs, bytes, s.studyId)) {
    throw StateError(
      'A folder for ${s.name} already exists but holds no '
      'results. Remove it from the Library and try again.',
    );
  }
  return s.studyId;
}

/// *Delete it*, for a sample: its folder, and nothing else.
void deleteSample(String docs, String studyId) {
  if (!isSampleStudyId(studyId)) return;
  final dir = Directory('$docs/studies/$studyId');
  if (dir.existsSync()) dir.deleteSync(recursive: true);
}
