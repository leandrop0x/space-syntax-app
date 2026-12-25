import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foreground/delta_diff.dart';
import 'package:foreground/gate_counts.dart';
import 'package:foreground/models.dart';
import 'package:foreground/paths.dart';
import 'package:foreground/screens/delta_panel.dart';
import 'package:foreground/screens/gate_counter_sheet.dart';
import 'package:foreground/screens/pin_screen.dart';

void main() {
  late Directory testRoot;

  setUpAll(() {
    testRoot = Directory.systemTemp.createTempSync('sg_v14_ui_');
    containerRoot = testRoot.path;
    Directory(appDocs).createSync(recursive: true);
  });

  tearDownAll(() {
    try {
      testRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('PinScreen Research Options are OFF by default and toggle cleanly', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: PinScreen()));
    await tester.pumpAndSettle();

    final toggle = find.byKey(const ValueKey('pin-research-options-toggle'));
    await tester.ensureVisible(toggle);
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    final lengthChip = find.byKey(const ValueKey('pin-weight-length'));
    await tester.ensureVisible(lengthChip);
    await tester.tap(lengthChip);
    await tester.pumpAndSettle();

    final slopeSwitch = find.byKey(const ValueKey('pin-slope-toggle'));
    await tester.ensureVisible(slopeSwitch);
    await tester.tap(slopeSwitch);
    await tester.pumpAndSettle();

    expect(find.textContaining('Weighted: length'), findsOneWidget);
    expect(find.textContaining('3D Slope'), findsOneWidget);
  });

  testWidgets('GateCounterSheet records a gate and renders R² validation tab without overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tmp = Directory.systemTemp.createTempSync('sg_gate_ui_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final cols = {'NACH_R800': 0};
    final store = Float64List.fromList([1.2]);
    final seg = SegmentResult(
      's0', 'Main Ave', 'primary', 120, true,
      const [Offset(0, 0), Offset(120, 0)],
      SegValues(store, cols, 0),
    );
    final res = StudyResults(
      [seg], const ['800'], const {}, 1,
      const Rect.fromLTRB(0, -10, 120, 10), const [],
      14.55, 121.05, 0, 0,
    );

    var saved = <GateCount>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GateCounterSheet(
          results: res,
          studyDir: tmp.path,
          activeMeasureKey: 'NACH_R800',
          initialSegment: seg,
          initialGates: const [],
          onGatesChanged: (g) => saved = g,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('+1 Pedestrian'));
    await tester.tap(find.text('+1 Pedestrian'));
    await tester.pump();
    final saveBtn = find.textContaining('Save Gate G1');
    await tester.scrollUntilVisible(saveBtn, 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(saved.length, 1);
    expect(saved.first.ped, 2);

    await tester.tap(find.text('R² / Spearman Validation'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Record at least 3 field gate counts'), findsOneWidget);
  });

  testWidgets('DeltaComparisonCard toggles A / Δ / B modes cleanly', (tester) async {
    final cols = {'NACH_R800': 0};
    final store = Float64List.fromList([1.0]);
    final seg = SegmentResult(
      's0', 'Main Ave', 'primary', 120, true,
      const [Offset(0, 0), Offset(120, 0)],
      SegValues(store, cols, 0),
    );
    final diff = DeltaComparison(
      baselineName: 'Before',
      alternateName: 'After',
      measureKey: 'NACH_R800',
      segments: [
        DeltaSegment(
          segment: seg,
          beforeVal: 1.0,
          afterVal: 1.25,
          delta: 0.25,
          pctChange: 25.0,
          deltaClass: DeltaClass.gained,
        ),
      ],
      closedSegments: const [],
      topGainers: [
        DeltaSegment(
          segment: seg,
          beforeVal: 1.0,
          afterVal: 1.25,
          delta: 0.25,
          pctChange: 25.0,
          deltaClass: DeltaClass.gained,
        ),
      ],
      topRelief: const [],
      matchedCount: 1,
      addedCount: 0,
      closedCount: 0,
      meanDelta: 0.25,
    );

    var mode = 'delta';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DeltaComparisonCard(
          delta: diff,
          viewMode: mode,
          onViewModeChanged: (m) => mode = m,
          onSelectSegment: (_) {},
          onClose: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A Before'));
    expect(mode, 'before');
  });
}
