// Credits & lineage: the published mathematical foundations, open-source
// software, and open map data behind StreetGraph.

import 'package:flutter/material.dart';

import 'breakpoints.dart';
import 'nav.dart';
import 'tutorial_screen.dart';

const _bg = Color(0xFF0E141B);
const _surface = Color(0xFF141C24);
const _border = Color(0xFF222D38);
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
    'Mathematical foundations',
    'Published algorithms and spatial network theory',
    [
      _Credit('Edsger W. Dijkstra (1959)',
          'Shortest-path search on weighted graphs - the foundation of StreetGraph\'s continuous-angle least-turn routing.'),
      _Credit('Ulrik Brandes (2001)',
          '"A faster algorithm for betweenness centrality" (Journal of Mathematical Sociology 25(2)) - exact reverse-DAG accumulation with symmetric fractional splitting over tied shortest paths.'),
      _Credit('Bill Hillier & Julienne Hanson (1984); Bill Hillier (1996)',
          'The Social Logic of Space and Space is the Machine - spatial configuration, natural movement, and urban centrality.'),
      _Credit('Hillier & Iida (2005); Turner (2007)',
          'Angular least-turn distance on road-centre-line street segment networks.'),
      _Credit('Hillier, Yang & Turner (2012)',
          '"Normalising least angle choice in Depthmap" (JOSS 3(2), Appendix 2) - the NACH and NAIN normalisation formulas reported by StreetGraph.'),
    ],
  ),
  (
    'Network preparation',
    'OpenStreetMap cleaning and edge-effect practice',
    [
      _Credit('Kolovou, Gil, Karimi, Law & Versluis (2017)',
          'Road-centre-line simplification principles for angular segment analysis (SSS11) - the basis of the automatic cleanup rules and optional curve-splitting tolerance.'),
      _Credit('Jorge Gil (2017)',
          'Street network analysis "edge effects" (EPB) - why every study here is computed on a buffered network (2x the largest radius).'),
    ],
  ),
  (
    'StreetGraph engine & external benchmark',
    'Independent implementation and academic cross-check',
    [
      _Credit('StreetGraph Core (MIT / Apache-2.0)',
          'An independent clean-room Rust engine written from scratch using continuous-angle route-bounded Dijkstra, Pareto metric-dominance re-opening at finite radii, and strictly-intermediate Brandes (2001) fractional betweenness. Contains zero code from depthmapX or salalib. Every cleanup action is logged in the exported bundle.'),
      _Credit('External validation reference: depthmapX',
          'depthmapX development team. (2020). depthmapX (Version 0.8.0) [Computer software]. Retrieved from https://github.com/SpaceGroupUCL/depthmapX/ — Referenced strictly as an independent external academic benchmark (tested with depthmapXcli v0.9.1) to cross-check directional agreement on real cities. StreetGraph is an independent project with no affiliation with, endorsement by, or code from the depthmapX maintainers or UCL Space Syntax Laboratory.'),
      _Credit('IBM Plex typography',
          'IBM Plex Sans and IBM Plex Mono (c) IBM Corp., licensed under the SIL Open Font License 1.1, bundled for consistent cross-platform layout and full Unicode PDF atlases.'),
    ],
  ),
  (
    'Open map data',
    'What the street networks and basemaps are made of',
    [
      _Credit('OpenStreetMap contributors',
          'Street networks (c) OpenStreetMap contributors, Open Database License (ODbL). Exports from StreetGraph are ODbL open data.'),
      _Credit('Geofabrik',
          'Regional OSM extracts powering offline network regions.'),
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

  /// Phone: one column of sections.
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

  /// Tablet and desktop: two balanced reading-width columns.
  Widget _wide() {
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
            Text('Methods & credits',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: _text,
                    height: 1.15)),
            Text('The literature, independent engine & open data behind StreetGraph',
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
        'StreetGraph is an independent open-source urban network analysis tool '
        '(MIT / Apache-2.0). Errors and simplifications are ours alone.',
        style: TextStyle(
            fontSize: 11.5, fontStyle: FontStyle.italic, color: _dim));
}
