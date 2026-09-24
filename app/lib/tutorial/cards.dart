// P29: the tutorial's cards are data — app/assets/onboarding/cards.json — so
// the owner can change the words without touching code. This file only reads
// them. The text is the architect's draft from the sources, approved
// provisionally by the owner (docs/onboarding-cards-draft.md); `approved` is
// carried for the record and ignored by the app.

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

const tutorialCardsAsset = 'assets/onboarding/cards.json';

/// The controls a card can point at on the results screen. Each exists in
/// both the phone and the wide layout (tested).
const tutorialAnchors = [
  'map',
  'depth',
  'measures',
  'legend',
  'satellite',
  'radii',
];

/// What the results screen shows while a card is up.
class CardScreen {
  /// NACH or NAIN; null leaves the measure as it is.
  final String? measure;

  /// A radius label ('400'), 'max' for the study's largest; null leaves it.
  final String? radius;

  /// The streets drawn uncoloured — before the measures are introduced, so
  /// the colours cannot give the answer away.
  final bool plain;

  /// Card 1: the analyst taps the street they think is most connected.
  final bool awaitGuess;

  /// Mark the tapped street (cards 2 and 4).
  final bool markGuess;

  /// Card 2: the depth tool, run from the tapped street.
  final bool depthFromGuess;

  final bool legendOpen;

  /// Satellite strength (0..1) to set on the existing control.
  final double? satellite;

  /// Card 6: a button that switches NACH and NAIN over the satellite.
  final bool switchMeasures;

  /// Card 7: the streets in the top class of both NACH and NAIN.
  final bool highInBoth;

  /// The last card: keep / delete / drop your own pin.
  final bool end;

  const CardScreen({
    this.measure,
    this.radius,
    this.plain = false,
    this.awaitGuess = false,
    this.markGuess = false,
    this.depthFromGuess = false,
    this.legendOpen = false,
    this.satellite,
    this.switchMeasures = false,
    this.highInBoth = false,
    this.end = false,
  });

  factory CardScreen.fromJson(Map<String, dynamic>? m) {
    if (m == null) return const CardScreen();
    return CardScreen(
      measure: m['measure'] as String?,
      radius: m['radius'] as String?,
      plain: m['plain'] == true,
      awaitGuess: m['awaitGuess'] == true,
      markGuess: m['markGuess'] == true,
      depthFromGuess: m['depthFromGuess'] == true,
      legendOpen: m['legendOpen'] == true,
      satellite: (m['satellite'] as num?)?.toDouble(),
      switchMeasures: m['switchMeasures'] == true,
      highInBoth: m['highInBoth'] == true,
      end: m['end'] == true,
    );
  }
}

class CardRow {
  final String icon, title, body;
  const CardRow(this.icon, this.title, this.body);
}

class TutorialCard {
  final String id, title, body;
  final String? source, anchor, question;
  final List<CardRow> rows;
  final CardScreen screen;
  final bool optional;
  final String? approved;

  const TutorialCard({
    required this.id,
    required this.title,
    required this.body,
    this.source,
    this.anchor,
    this.question,
    this.rows = const [],
    this.screen = const CardScreen(),
    this.optional = false,
    this.approved,
  });

  factory TutorialCard.fromJson(Map<String, dynamic> m) => TutorialCard(
    id: m['id'] as String,
    title: m['title'] as String,
    body: m['body'] as String,
    source: m['source'] as String?,
    anchor: m['anchor'] as String?,
    question: m['question'] as String?,
    rows: [
      for (final r
          in ((m['rows'] as List?) ?? const []).cast<Map<String, dynamic>>())
        CardRow(r['icon'] as String, r['title'] as String, r['body'] as String),
    ],
    screen: CardScreen.fromJson(m['screen'] as Map<String, dynamic>?),
    optional: m['optional'] == true,
    approved: m['approved']?.toString(),
  );
}

/// The deck: the welcome card (today's one-screen introduction), the cards
/// taught on the results screen in order, and the optional ones offered after
/// the last as "One more idea".
class TutorialDeck {
  final TutorialCard welcome;
  final List<TutorialCard> path;
  final List<TutorialCard> optional;
  const TutorialDeck(this.welcome, this.path, this.optional);

  /// The card taught while the map downloads (card 1).
  TutorialCard get first => path.first;

  static TutorialDeck parse(String json) {
    final m = jsonDecode(json) as Map<String, dynamic>;
    final all = [
      for (final c in (m['cards'] as List).cast<Map<String, dynamic>>())
        TutorialCard.fromJson(c),
    ];
    if (all.length < 3) {
      throw const FormatException('the tutorial needs more cards');
    }
    for (final c in all) {
      if (c.anchor != null && !tutorialAnchors.contains(c.anchor)) {
        throw FormatException(
          'card ${c.id} points at an unknown control: ${c.anchor}',
        );
      }
    }
    final rest = all.skip(1);
    return TutorialDeck(
      all.first,
      [
        for (final c in rest)
          if (!c.optional) c,
      ],
      [
        for (final c in rest)
          if (c.optional) c,
      ],
    );
  }

  /// Set only by tests, to skip the asset bundle, whose loading does not run
  /// under a widget test's clock. Null in the app.
  static TutorialDeck? debugDeck;

  static Future<TutorialDeck> load() async =>
      debugDeck ?? parse(await rootBundle.loadString(tutorialCardsAsset));
}
