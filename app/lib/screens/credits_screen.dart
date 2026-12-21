// Credits & lineage: the research corpus, open-source software, and data this
// app draws from. Reached from the Studies screen. Every methods choice in the
// engine traces to this literature (docs/methods-spec.md is the contract).

import 'package:flutter/material.dart';

import 'breakpoints.dart';
import 'nav.dart';
import 'tutorial_screen.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _accent = Color(0xFF3FB3C6);

class _Credit {
  final String title;
  final String detail;
  const _Credit(this.title, this.detail);
}

const _sections = <(String, String, List<_Credit>)>[
  (
    'Foundations',
    'The theory this app operationalises',
    [
      _Credit('Bill Hillier & Julienne Hanson',
          'The Social Logic of Space (1984) - the founding work of space syntax.'),
      _Credit('Bill Hillier',
          'Space is the Machine (1996) - configuration, natural movement, centrality.'),
      _Credit('Alasdair Turner',
          'Angular segment analysis (2001) and the tulip-bin approximation this engine mirrors (1024 bins).'),
      _Credit('Hillier, Yang & Turner',
          '"Normalising least angle choice in Depthmap" (JOSS 2012) - the NACH and NAIN measures this app reports.'),
    ],
  ),
  (
    'Methods this engine follows',
    'Network preparation and validation practice',
    [
      _Credit('Kolovou, Gil, Karimi, Law & Versluis',
          'Road-centre-line simplification principles for angular segment analysis (SSS11, 2017) - the basis of the automatic cleanup rules.'),
      _Credit('Jorge Gil',
          'Street network analysis "edge effects" (EPB 2017) - why every study here is computed on a buffered network (2x the largest radius).'),
      _Credit('Space Syntax OpenMapping',
          'Space Syntax Ltd - the open GB model whose conventions guide validation.'),
    ],
  ),
  (
    'Software lineage',
    'Open source this app learns from and validates against',
    [
      _Credit('Tasos Varoudis',
          'Maintainer of depthmapX since 2011 and copyright holder on the majority of salalib - including segmtulip.cpp, the file this engine\'s radius-bounded traversal is a port of. UCL Depthmap was an academic program that had stopped; he took it on, opened it up and has kept it alive for fifteen years. Every number this app reports is checked against his work, and without it there would be nothing to check against.'),
      _Credit('Petros Koutsolampros & Christian Sailer',
          'The modern depthmapX: the refactor that made salalib legible, and depthmapXcli - the command-line build this app\'s validation rig runs as its oracle.'),
      _Credit('depthmapX / salalib',
          'Born as UCL Depthmap by Alasdair Turner ((c) 2000-2010 University College London); open-sourced and maintained as depthmapX by Tasos Varoudis ((c) 2011-) with Petros Koutsolampros, Christian Sailer and contributors at the UCL Space Syntax Laboratory. GPLv3, github.com/SpaceGroupUCL/depthmapX.'),
      _Credit('QGIS Space Syntax Toolkit',
          'SpaceGroupUCL/qgisSpaceSyntaxToolkit - Jorge Gil and contributors; RCL cleaner and network segmenter by Ioanna Kolovou (Space Syntax Ltd). The duplicate-removal and endpoint-healing rules follow its cleaner.'),
      _Credit('This app\'s engine',
          'A port, in Rust, of depthmapX\'s tulip-1024 angular segment analysis (salalib, GPLv3) on OpenStreetMap road-centre lines. Its traversal follows salalib\'s: same bucket queue, same per-radius coverage mask, same tie-breaks - because matching the field\'s published numbers means computing the same thing, not something defensible. Every cleanup action is logged in the exported bundle.'),
      _Credit('IBM Plex typography',
          'IBM Plex Sans and IBM Plex Mono (c) IBM Corp., licensed under the SIL Open Font License 1.1, bundled for consistent cross-platform layout and full Unicode PDF atlases.'),
    ],
  ),
  (
    'Data',
    'What the maps are made of',
    [
      _Credit('OpenStreetMap contributors',
          'Street networks (c) OpenStreetMap contributors, Open Database License (ODbL). Exports from this app are ODbL open data.'),
      _Credit('Geofabrik', 'Philippines OSM extracts powering the offline network cells.'),
      _Credit('Esri World Imagery',
          'Satellite basemap - Esri, Maxar, Earthstar Geographics, and the GIS User Community.'),
    ],
  ),
];

class CreditsScreen extends StatelessWidget {
  const CreditsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WindowTitle(title: 'Credits', child: _page(context));
  }

  Widget _page(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) => isWide(c) ? _wide() : _compact(),
        ),
      ),
    );
  }

  /// Phone: one column of sections (unchanged).
  Widget _compact() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 12),
              _header(),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(top: 8, bottom: 24),
                  children: [
                    for (final sec in _sections) ..._section(sec),
                    const SizedBox(height: 20),
                    _footnote(),
                  ],
                ),
              ),
            ]),
          ),
        ),
      );

  /// Tablet and desktop (P23): the sections in two columns, each kept to a
  /// reading measure, so the page uses the window without a line of prose
  /// running its full width.
  Widget _wide() {
    // balance the columns by how many credits each holds
    final left = <(String, String, List<_Credit>)>[];
    final right = <(String, String, List<_Credit>)>[];
    var nl = 0, nr = 0;
    for (final sec in _sections) {
      if (nl <= nr) {
        left.add(sec);
        nl += sec.$3.length;
      } else {
        right.add(sec);
        nr += sec.$3.length;
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 12),
        _header(),
        const SizedBox(height: 8),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8, bottom: 24),
            child: Center(
              child: ConstrainedBox(
                key: const ValueKey('credits-columns'),
                constraints: const BoxConstraints(maxWidth: 2 * readingWidth + 32),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [for (final sec in left) ..._section(sec)]),
                    ),
                    const SizedBox(width: 32),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [for (final sec in right) ..._section(sec)]),
                    ),
                  ]),
                  const SizedBox(height: 20),
                  _footnote(),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _header() => Row(children: [
        const BackHome(showHome: false),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Standing on shoulders',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: _text,
                    height: 1.15)),
            Text('The research, software & data behind this app',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: _dim, height: 1.25)),
          ]),
        ),
        const SizedBox(width: 8),
        Builder(
          builder: (context) => OutlinedButton.icon(
            key: const ValueKey('credits-tutorial'),
            style: OutlinedButton.styleFrom(
              foregroundColor: _text,
              side: const BorderSide(color: _border),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const TutorialFlow(fromCredits: true))),
            icon: const Icon(Icons.school_outlined, size: 16, color: _accent),
            label: const Text('Tutorial', style: TextStyle(fontSize: 12.5)),
          ),
        ),
      ]);

  List<Widget> _section((String, String, List<_Credit>) sec) {
    final (title, sub, credits) = sec;
    return [
      const SizedBox(height: 14),
      Text(title.toUpperCase(),
          style: const TextStyle(
              fontSize: 11,
              fontFamily: 'IBMPlexMono',
              letterSpacing: 1.5,
              color: _accent)),
      Text(sub, style: const TextStyle(fontSize: 11.5, color: _dim)),
      const SizedBox(height: 8),
      Container(
        decoration: BoxDecoration(
          color: _surface,
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(children: [
          for (var i = 0; i < credits.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, color: _border),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(credits[i].title,
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _text)),
                    const SizedBox(height: 3),
                    Text(credits[i].detail,
                        style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: Color(0xFF9AA5B2))),
                  ]),
            ),
          ],
        ]),
      ),
    ];
  }

  Widget _footnote() => const Text(
        'This app stands on four decades of space syntax research. '
        'Errors and simplifications are ours, not theirs.',
        style: TextStyle(
            fontSize: 11.5, fontStyle: FontStyle.italic, color: _dim));
}
