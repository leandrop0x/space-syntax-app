// P29: the onboarding tutorial — a first study of your own streets, taught
// card by card from the space syntax literature (docs/onboarding-tutorial-
// design-2026-09-24.md; the words: app/assets/onboarding/cards.json).
//
// The flow: the welcome card (today's one-screen introduction) → one plain
// sentence about location → the analyst's location, and a small walkable
// study there through the normal download and progress screens, with card 1
// taught while the map comes in → the results screen with the guided layer.
// Declined, failed or offline: a bundled sample instead, saying why.
//
// Shown by itself once (first run, the `onboarded` flag); re-opened from
// Credits. Finishing or skipping writes the flag.

import 'package:flutter/material.dart';

import '../acquire.dart' show acquireExtract, fetchRadiusFor;
import '../location.dart';
import '../paths.dart';
import '../pipeline.dart';
import '../study_store.dart';
import '../tutorial/cards.dart';
import '../tutorial/overlay.dart';
import '../tutorial/samples.dart';
import '../tutorial/tutorial.dart';
import 'breakpoints.dart';
import 'onboarding_screen.dart';
import 'pin_screen.dart';
import 'pipeline_screen.dart';
import 'results_screen.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _accent = Color(0xFFE8C06A);

/// The tutorial's first study: walkable, study 800 m, R400 + R800, no Rn —
/// small enough to run in seconds (design study §2).
const tutorialStudyM = 800.0;
const tutorialRadii = [400.0, 800.0];

/// The one sentence before the system's location prompt — the privacy
/// policy's own words.
const tutorialLocationSentence =
    'The tutorial runs on the streets around you. Your location stays on this '
    'device; the map around it is downloaded, as for any study.';

enum TutorialOutcome { skippedAtWelcome }

class TutorialFlow extends StatefulWidget {
  final bool fromCredits;

  /// Test seams: where the device is, and how the map is fetched.
  final Future<(double, double)> Function()? locate;
  final Future<String> Function(
    double lat,
    double lon,
    double fetchR,
    void Function(String) onStatus,
  )?
  acquire;

  const TutorialFlow({
    super.key,
    this.fromCredits = false,
    this.locate,
    this.acquire,
  });

  @override
  State<TutorialFlow> createState() => _TutorialFlowState();
}

enum _Stage { welcome, location, fetching, samples }

class _TutorialFlowState extends State<TutorialFlow> {
  TutorialDeck? _deck;
  String? _loadError;
  _Stage _stage = _Stage.welcome;
  String _status = '';
  String? _reason;
  bool _busy = false;

  String get _docs => appDocs;

  @override
  void initState() {
    super.initState();
    _deck = TutorialDeck.debugDeck;
    if (_deck != null) return;
    TutorialDeck.load()
        .then((d) {
          if (mounted) setState(() => _deck = d);
        })
        .catchError((Object e) {
          if (mounted) setState(() => _loadError = '$e');
        });
  }

  @override
  Widget build(BuildContext context) {
    final deck = _deck;
    if (deck == null) {
      return Scaffold(
        backgroundColor: _bg,
        body: Center(
          child: _loadError == null
              ? const CircularProgressIndicator(color: _dim)
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'The tutorial could not be opened: $_loadError',
                        style: const TextStyle(color: _text),
                      ),
                      TextButton(
                        onPressed: _skipAtWelcome,
                        child: const Text(
                          'Continue',
                          style: TextStyle(color: _dim),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }
    return switch (_stage) {
      _Stage.welcome => OnboardingScreen(
        card: deck.welcome,
        startLabel: 'Start the tutorial',
        onStart: () => setState(() => _stage = _Stage.location),
        onSkip: _skipAtWelcome,
      ),
      _Stage.location || _Stage.fetching => _page(_locationBody(deck)),
      _Stage.samples => _page(_samplesBody()),
    };
  }

  void _skipAtWelcome() {
    markOnboarded(_docs);
    Navigator.of(context).pop(TutorialOutcome.skippedAtWelcome);
  }

  // ---------- pages ----------

  Widget _page(Widget body) => Scaffold(
    backgroundColor: _bg,
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, c) => Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isWide(c) ? readingWidth : 480,
              ),
              child: body,
            ),
          ),
        ),
      ),
    ),
  );

  Widget _skipButton() => TextButton(
    key: const ValueKey('tutorial-flow-skip'),
    onPressed: _skipAtWelcome,
    child: const Text('Skip tutorial', style: TextStyle(color: _dim)),
  );

  Widget _locationBody(TutorialDeck deck) {
    final fetching = _stage == _Stage.fetching;
    return Column(
      key: const ValueKey('tutorial-location'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'A first study of your own streets',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w600,
            color: _text,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          tutorialLocationSentence,
          key: ValueKey('tutorial-location-sentence'),
          style: TextStyle(fontSize: 15, color: _text, height: 1.5),
        ),
        const SizedBox(height: 8),
        const Text(
          'A walkable study, 800 m around you, at radii of 400 and 800 m - it takes seconds once the map is here.',
          style: TextStyle(fontSize: 13.5, color: _dim, height: 1.5),
        ),
        const SizedBox(height: 22),
        if (fetching) ...[
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: _dim),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _status.isEmpty ? 'Finding where you are...' : _status,
                  key: const ValueKey('tutorial-status'),
                  style: const TextStyle(color: _dim, fontSize: 13.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          FirstCardBanner(card: deck.first),
        ] else ...[
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton(
              key: const ValueKey('tutorial-use-location'),
              style: FilledButton.styleFrom(
                backgroundColor: _text,
                foregroundColor: _bg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(25),
                ),
              ),
              onPressed: _busy ? null : _useLocation,
              child: const Text(
                'Use where I am',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton(
              key: const ValueKey('tutorial-use-sample'),
              style: OutlinedButton.styleFrom(
                foregroundColor: _text,
                side: const BorderSide(color: _border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              onPressed: _busy ? null : () => _toSamples(null),
              child: const Text('Use a sample instead'),
            ),
          ),
          const SizedBox(height: 6),
          Center(child: _skipButton()),
        ],
      ],
    );
  }

  Widget _samplesBody() => Column(
    key: const ValueKey('tutorial-samples'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Try it on a sample',
        style: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          color: _text,
        ),
      ),
      const SizedBox(height: 10),
      if (_reason != null) ...[
        Text(
          _reason!,
          key: const ValueKey('tutorial-reason'),
          style: const TextStyle(fontSize: 14, color: _accent, height: 1.45),
        ),
        const SizedBox(height: 10),
      ],
      const Text(
        'Two finished walkable studies come with the app: no network and no location needed.',
        style: TextStyle(fontSize: 14, color: _dim, height: 1.45),
      ),
      const SizedBox(height: 16),
      for (final s in tutorialSamples)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: InkWell(
            key: ValueKey('tutorial-sample-${s.slug}'),
            borderRadius: BorderRadius.circular(14),
            onTap: _busy ? null : () => _openSample(s),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _surface,
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.name.replaceAll(' (sample)', ''),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: _text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    s.place,
                    style: const TextStyle(fontSize: 13, color: _dim),
                  ),
                ],
              ),
            ),
          ),
        ),
      const SizedBox(height: 6),
      const Text(osmAttribution, style: TextStyle(fontSize: 11, color: _dim)),
      const SizedBox(height: 6),
      Center(child: _skipButton()),
    ],
  );

  // ---------- the two paths ----------

  void _toSamples(String? reason) {
    if (!mounted) return;
    setState(() {
      _stage = _Stage.samples;
      _reason = reason;
      _busy = false;
    });
  }

  static String _plain(Object e) =>
      '$e'.replaceFirst(RegExp(r'^(Exception|StateError|Bad state): ?'), '');

  Future<void> _useLocation() async {
    setState(() {
      _busy = true;
      _stage = _Stage.fetching;
      _status = '';
    });
    final (double, double) where;
    try {
      where = await (widget.locate ?? currentLatLon)();
    } catch (e) {
      _toSamples('Your location is not available: ${_plain(e)}');
      return;
    }
    final (lat, lon) = where;
    final id = studyIdOf(lat, lon, 'pedestrian');
    final existing = readStudy('$_docs/studies/$id');
    if (existing != null) {
      // never run over a study the analyst already has here
      final radii = existing.radii;
      if (existing.hasPayload &&
          existing.status == StudyStatus.complete &&
          radii.contains(400.0) &&
          radii.contains(800.0)) {
        await _openExisting(existing);
      } else {
        _toSamples(
          'You already have a walkable study at this spot, and the '
          'tutorial leaves it as it is.',
        );
      }
      return;
    }
    final fetchR = fetchRadiusFor(tutorialRadii.last, tutorialStudyM);
    final String extract;
    try {
      void status(String s) {
        if (mounted) setState(() => _status = s);
      }

      extract = widget.acquire != null
          ? await widget.acquire!(lat, lon, fetchR, status)
          : await acquireExtract(
              docs: _docs,
              lat: lat,
              lon: lon,
              fetchR: fetchR,
              onStatus: status,
            );
    } catch (e) {
      _toSamples('The map around you could not be downloaded: ${_plain(e)}');
      return;
    }
    final live = StudyRun.active;
    if (live != null && live.busy) {
      _toSamples(
        'Another study is running on this device; the tutorial uses a sample meanwhile.',
      );
      return;
    }
    final run = await StudyRun.claim(
      StudyParams(
        lat: lat,
        lon: lon,
        studyM: tutorialStudyM,
        radii: tutorialRadii,
        includePrivate: true,
        docs: _docs,
        graphVariant: 'pedestrian',
        name: 'My first study',
      ),
      extractPath: extract,
    );
    if (!mounted) return;
    if (run == null) {
      _toSamples(
        'Another study is using the engine; the tutorial uses a sample meanwhile.',
      );
      return;
    }
    // held off iCloud until the analyst keeps it
    updateStudyMeta(run.studyDir, {tutorialHoldKey: true});
    setState(() {
      _busy = false;
      _stage = _Stage.location;
    });
    final deck = _deck!;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PipelineScreen(
          run: run,
          autoRun: true,
          banner: FirstCardBanner(card: deck.first, compact: true),
          onFinished: (r) => _openResults(
            studyId: r.params.studyId,
            kind: TutorialStudyKind.made,
            replace: true,
            build: (ctl) => ResultsScreen(
              results: r.results!,
              place: _coords(lat, lon),
              studyName: r.name,
              gates: r.gates,
              canRoute: true,
              studyId: r.params.studyId,
              studyM: tutorialStudyM,
              tutorial: ctl,
              onTutorialExit: (e) => _exit(ctl, e),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openExisting(StudyEntry e) async {
    final res = await parseStudyFileBg(
      '${e.dir}/engine_out.json',
      e.lat,
      e.lon,
      graphVariant: e.graphVariant,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _stage = _Stage.location;
    });
    _openResults(
      studyId: e.id,
      // one the tutorial made before and never finished is still its own:
      // held off iCloud, and released or deleted at the end as ever
      kind: e.meta[tutorialHoldKey] == true
          ? TutorialStudyKind.made
          : TutorialStudyKind.existing,
      build: (ctl) => ResultsScreen(
        results: res,
        place: e.coords,
        studyName: e.name,
        studyId: e.id,
        studyM: e.studyM,
        onPrepareRoute: () => prepareRouting(_params(e.lat, e.lon), const []),
        tutorial: ctl,
        onTutorialExit: (x) => _exit(ctl, x),
      ),
    );
  }

  Future<void> _openSample(TutorialSample s) async {
    setState(() => _busy = true);
    try {
      final id = await installSample(_docs, s);
      final dir = '$_docs/studies/$id';
      final res = await parseStudyFileBg(
        '$dir/engine_out.json',
        s.lat,
        s.lon,
        graphVariant: 'pedestrian',
      );
      if (!mounted) return;
      setState(() => _busy = false);
      _openResults(
        studyId: id,
        kind: TutorialStudyKind.sample,
        build: (ctl) => ResultsScreen(
          results: res,
          place: _coords(s.lat, s.lon),
          studyName: s.name,
          studyId: id,
          studyM: tutorialStudyM,
          onPrepareRoute: () => prepareRouting(
            _params(s.lat, s.lon),
            const [],
            mapPath: '$dir/$sampleMapFile',
          ),
          tutorial: ctl,
          onTutorialExit: (e) => _exit(ctl, e),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('The sample could not be opened: ${_plain(e)}')),
      );
    }
  }

  StudyParams _params(double lat, double lon) => StudyParams(
    lat: lat,
    lon: lon,
    studyM: tutorialStudyM,
    radii: tutorialRadii,
    includePrivate: true,
    docs: _docs,
    graphVariant: 'pedestrian',
  );

  static String _coords(double lat, double lon) =>
      '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}';

  void _openResults({
    required String studyId,
    required TutorialStudyKind kind,
    required Widget Function(TutorialController) build,
    bool replace = false,
  }) {
    final ctl = TutorialController(
      deck: _deck!,
      docs: _docs,
      studyId: studyId,
      kind: kind,
    );
    final route = MaterialPageRoute<void>(builder: (_) => build(ctl));
    final nav = Navigator.of(context);
    if (replace) {
      nav.pushReplacement(route);
    } else {
      nav.push(route);
    }
  }

  /// The tutorial is over: back to the Library, or on to a pin of their own.
  void _exit(TutorialController ctl, TutorialExit e) {
    switch (e) {
      case TutorialExit.delete:
        ctl.delete();
      case TutorialExit.skip:
        ctl.skip();
      case TutorialExit.keep:
      case TutorialExit.pin:
        ctl.keep();
    }
    final nav = Navigator.of(context);
    nav.popUntil((r) => r.isFirst);
    if (e == TutorialExit.pin) {
      nav.push(MaterialPageRoute(builder: (_) => const PinScreen()));
    }
  }
}

/// Card 1, taught while the map comes in (on the progress screen too).
class FirstCardBanner extends StatelessWidget {
  final TutorialCard card;
  final bool compact;
  const FirstCardBanner({super.key, required this.card, this.compact = false});

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('tutorial-first-card'),
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: _surface,
      border: Border.all(color: _accent.withValues(alpha: 0.6)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'While your map comes in',
          style: TextStyle(fontSize: 11.5, color: _accent, letterSpacing: 0.4),
        ),
        const SizedBox(height: 4),
        Text(
          card.title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: _text,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          card.body,
          maxLines: compact ? 4 : null,
          overflow: compact ? TextOverflow.ellipsis : null,
          style: const TextStyle(fontSize: 13.5, color: _text, height: 1.45),
        ),
        if (card.source != null && !compact) ...[
          const SizedBox(height: 6),
          Text(
            'Source: ${card.source}',
            style: const TextStyle(
              fontSize: 11.5,
              color: _dim,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
        if (compact) ...[
          const SizedBox(height: 6),
          const Text(
            'Your streets are being prepared. When they are ready, you will tap the one you think is most connected.',
            style: TextStyle(fontSize: 12.5, color: _dim, height: 1.4),
          ),
        ],
      ],
    ),
  );
}
