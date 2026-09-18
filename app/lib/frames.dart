// Frames: named, saved views of a study (P13, docs/ux-round-2026-09-18.md §3).
//
// "Tighten the presentation so that we can zoom into a specific area." A
// frame is presentation: a centre and a ground extent, the measure, radius,
// filter and labels on screen when it was saved, and optionally a clip that
// dims everything outside it. It never touches the dashed circle, which is
// epistemics — where the numbers are valid, within Rmax of the pin — and
// moving it would misstate what the numbers mean.
//
// Frames live in the study's meta.json, so they survive a restart and travel
// with "Send to another device". They are what the picture export (§4)
// renders.

import 'study_store.dart';

enum FrameClip {
  /// the frame's own rectangle
  rect,

  /// the circle inscribed in it
  circle,
}

class StudyFrame {
  final String name;

  /// centre of the view
  final double lat, lon;

  /// ground metres the view spans, left to right and top to bottom. The
  /// extent — not a zoom level — so a frame saved on a phone fills a Mac
  /// window with the same area, and an export knows what to draw.
  final double widthM, heightM;
  final String measure; // NACH, NAIN, CH, TD, NC
  final String radius; // "1200", "n"

  /// foreground filter: null = off
  final double? threshold;
  final bool persistent;
  final bool labels;
  final FrameClip? clip;

  const StudyFrame({
    required this.name,
    required this.lat,
    required this.lon,
    required this.widthM,
    required this.heightM,
    required this.measure,
    required this.radius,
    this.threshold,
    this.persistent = true,
    this.labels = false,
    this.clip,
  });

  StudyFrame copyWith({String? name, FrameClip? clip, bool clearClip = false}) => StudyFrame(
        name: name ?? this.name,
        lat: lat,
        lon: lon,
        widthM: widthM,
        heightM: heightM,
        measure: measure,
        radius: radius,
        threshold: threshold,
        persistent: persistent,
        labels: labels,
        clip: clearClip ? null : (clip ?? this.clip),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'centre_lat': lat,
        'centre_lon': lon,
        'width_m': widthM,
        'height_m': heightM,
        'measure': measure,
        'radius': radius,
        if (threshold != null)
          'filter': {'threshold': threshold, 'persistent': persistent},
        'labels': labels,
        if (clip != null) 'clip': clip!.name,
      };

  static StudyFrame? fromJson(Object? o) {
    if (o is! Map) return null;
    try {
      final f = o['filter'] as Map?;
      return StudyFrame(
        name: (o['name'] as String?)?.trim().isNotEmpty == true
            ? (o['name'] as String).trim()
            : 'Frame',
        lat: (o['centre_lat'] as num).toDouble(),
        lon: (o['centre_lon'] as num).toDouble(),
        widthM: (o['width_m'] as num).toDouble(),
        heightM: (o['height_m'] as num).toDouble(),
        measure: (o['measure'] as String?) ?? 'NACH',
        radius: (o['radius'] as String?) ?? 'n',
        threshold: (f?['threshold'] as num?)?.toDouble(),
        persistent: f?['persistent'] != false,
        labels: o['labels'] == true,
        clip: switch (o['clip']) {
          'rect' => FrameClip.rect,
          'circle' => FrameClip.circle,
          _ => null,
        },
      );
    } catch (_) {
      return null;
    }
  }
}

List<StudyFrame> readFrames(String studyDir) {
  final raw = readStudyMeta(studyDir)?['frames'];
  if (raw is! List) return [];
  return [for (final o in raw) ?StudyFrame.fromJson(o)];
}

/// Replace the study's frames. Merged into meta.json like every other
/// write, so nothing else in the manifest is touched.
void writeFrames(String studyDir, List<StudyFrame> frames) {
  updateStudyMeta(studyDir, {
    'frames': [for (final f in frames) f.toJson()],
    'updated': DateTime.now().toUtc().toIso8601String(),
  });
}

/// A name no other frame of this study has: "Ayala Triangle", then
/// "Ayala Triangle 2".
String uniqueFrameName(String wanted, Iterable<StudyFrame> existing) {
  final base = wanted.trim().isEmpty ? 'Frame' : wanted.trim();
  final taken = existing.map((f) => f.name).toSet();
  if (!taken.contains(base)) return base;
  for (var i = 2;; i++) {
    if (!taken.contains('$base $i')) return '$base $i';
  }
}
