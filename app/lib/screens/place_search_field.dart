// One search field for a street, a square or a place (P24), on the pin screen
// and the region-download screen. Two sources, always in this order and
// always labelled, so the analyst can see where each result came from:
//
//   ON THIS DEVICE — names from the maps already downloaded (place_index.dart).
//                    Instant, offline, and nothing leaves the device.
//   APPLE MAPS     — Apple's search, for places not downloaded yet. Only on
//                    iOS and macOS, only when the channel exists, and only
//                    once something is typed: the text goes to Apple.
//   OPENSTREETMAP  — (build 52) the same job where Apple Maps is absent:
//                    Android, Linux, Windows. Photon suggests as you type;
//                    Enter asks Nominatim for a fuller search
//                    (osm_search.dart). Never shown beside Apple Maps, so
//                    the typed text only ever goes to one service.
//
// Picking a result hands its coordinate to the screen, which moves its map.

import 'dart:async';

import 'package:flutter/material.dart';

import '../apple_search.dart';
import '../osm_search.dart';
import '../paths.dart';
import '../place_index.dart';

const _surface = Color(0xFF161B22);
const _border = Color(0xFF232A33);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _teal = Color(0xFF3FB3C6);

class PlaceSearchField extends StatefulWidget {
  /// Where the map is now: nearer results rank first, and Apple's
  /// suggestions are biased to it.
  final ({double lat, double lon}) Function() near;

  /// A result was picked: move the map there.
  final void Function(double lat, double lon, String label) onPick;

  /// How the local index is loaded; tests pass their own.
  final Future<PlaceIndex> Function()? loadIndex;

  const PlaceSearchField(
      {super.key, required this.near, required this.onPick, this.loadIndex});

  @override
  State<PlaceSearchField> createState() => PlaceSearchFieldState();
}

class PlaceSearchFieldState extends State<PlaceSearchField> {
  final _ctl = TextEditingController();
  final _focus = FocusNode();
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  final _tapGroup = Object();
  PlaceIndex? _index;
  bool _apple = false;
  // Apple Maps absent: OpenStreetMap search instead. False until the
  // platform check answers, so an Apple device never asks both.
  bool _osm = false;
  List<PlaceEntry> _local = const [];
  List<AppleSuggestion> _appleHits = const [];
  bool _appleWaiting = false;
  List<OsmPlace> _osmHits = const [];
  bool _osmWaiting = false;
  // the hits came from Enter (Nominatim), not typing (Photon)
  bool _osmFull = false;
  Timer? _debounce;
  int _seq = 0;
  String? _resolving;

  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _portal.show();
    AppleSearch.available().then((a) {
      if (!mounted) return;
      setState(() {
        _apple = a;
        _osm = !a;
      });
      // typed before the check answered: ask now
      if (_ctl.text.trim().length >= 2) _changed(_ctl.text);
    });
    _focus.addListener(() {
      if (_focus.hasFocus) _loadIndex();
      if (mounted) setState(() {});
    });
  }

  /// The index is read the first time the analyst goes to search, not when
  /// the screen opens: the first scan of a large region or study map takes
  /// seconds and a few hundred MB, which a phone should not spend — perhaps
  /// beside a running analysis — for a search nobody asked for.
  void _loadIndex() {
    if (_loading || _index != null) return;
    _loading = true;
    (widget.loadIndex ?? () => PlaceIndex.load(appDocs))()
        .then((i) {
          if (!mounted) return;
          setState(() => _index = i);
          _searchLocal();
        })
        .catchError((_) {
          if (mounted) setState(() => _index = PlaceIndex.empty);
        });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _searchLocal() {
    final i = _index;
    if (i == null) return;
    final at = widget.near();
    setState(() => _local = i.search(_ctl.text, nearLat: at.lat, nearLon: at.lon));
  }

  void _changed(String q) {
    _searchLocal();
    _debounce?.cancel();
    final seq = ++_seq;
    if (q.trim().length < 2 || (!_apple && !_osm)) {
      setState(() {
        _appleHits = const [];
        _appleWaiting = false;
        _osmHits = const [];
        _osmWaiting = false;
        _osmFull = false;
      });
      return;
    }
    if (_osm) {
      setState(() {
        _osmWaiting = true;
        _osmFull = false;
      });
      // Photon is asked only after a pause in typing, not per keystroke
      _debounce = Timer(const Duration(milliseconds: 450), () async {
        final at = widget.near();
        final hits = await OsmSearch.suggest(q, lat: at.lat, lon: at.lon);
        if (!mounted || seq != _seq) return;
        setState(() {
          _osmHits = hits;
          _osmWaiting = false;
        });
      });
      return;
    }
    setState(() => _appleWaiting = true);
    // Apple is asked only after a pause in typing, not per keystroke
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final at = widget.near();
      final hits = await AppleSearch.complete(q, lat: at.lat, lon: at.lon);
      if (!mounted || seq != _seq) return;
      setState(() {
        _appleHits = hits;
        _appleWaiting = false;
      });
    });
  }

  /// Enter: the fuller OpenStreetMap search (Nominatim), never as you type.
  Future<void> _submitted(String q) async {
    if (!_osm || q.trim().length < 2) return;
    _debounce?.cancel();
    final seq = ++_seq;
    setState(() {
      _osmWaiting = true;
      _osmFull = true;
    });
    final at = widget.near();
    final hits = await OsmSearch.search(q, lat: at.lat, lon: at.lon);
    if (!mounted || seq != _seq) return;
    setState(() {
      _osmHits = hits;
      _osmWaiting = false;
    });
  }

  void _pick(double lat, double lon, String label) {
    _debounce?.cancel();
    _seq++;
    _focus.unfocus();
    setState(() {
      _ctl.text = label;
      _local = const [];
      _appleHits = const [];
      _appleWaiting = false;
      _osmHits = const [];
      _osmWaiting = false;
      _osmFull = false;
    });
    widget.onPick(lat, lon, label);
  }

  Future<void> _pickApple(AppleSuggestion s) async {
    setState(() => _resolving = s.title);
    final r = await AppleSearch.resolve(s.index);
    if (!mounted) return;
    setState(() => _resolving = null);
    if (r == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Apple Maps could not place "${s.title}"')));
      return;
    }
    _pick(r.lat, r.lon, r.name.isEmpty ? s.title : r.name);
  }

  bool get _open => _focus.hasFocus && _ctl.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final fieldWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 48;
        final borderRadius = BorderRadius.circular(12);
        return CompositedTransformTarget(
          link: _link,
          child: OverlayPortal(
            controller: _portal,
            overlayChildBuilder: (overlayCtx) {
              if (!_open) return const SizedBox.shrink();
              return Positioned(
                width: fieldWidth,
                child: CompositedTransformFollower(
                  link: _link,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomLeft,
                  followerAnchor: Alignment.topLeft,
                  offset: const Offset(0, 6),
                  child: TapRegion(
                    groupId: _tapGroup,
                    child: Material(
                      type: MaterialType.transparency,
                      child: Container(
                        key: const ValueKey('place-search-results'),
                        constraints: const BoxConstraints(maxHeight: 320),
                        decoration: BoxDecoration(
                          color: _surface,
                          border: Border.all(color: _border),
                          borderRadius: borderRadius,
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x80000000),
                              blurRadius: 18,
                              offset: Offset(0, 8),
                            ),
                          ],
                        ),
                        child: ListView(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          children: [
                            _section(
                              'ON THIS DEVICE',
                              'from your downloaded maps - nothing leaves the device',
                              key: const ValueKey('place-search-local'),
                            ),
                            if (_index == null)
                              _note('Reading your downloaded maps…')
                            else if (_ctl.text.trim().length < 2)
                              _note('Type at least two letters')
                            else if (_local.isEmpty)
                              _note('No street or square by that name in your downloaded maps')
                            else
                              for (final e in _local)
                                _row(
                                  e.kind == 'square'
                                      ? Icons.crop_square
                                      : Icons.signpost_outlined,
                                  e.name,
                                  e.source,
                                  () => _pick(e.lat, e.lon, e.name),
                                ),
                            if (_apple) ...[
                              const Divider(height: 14, color: _border),
                              _section(
                                'APPLE MAPS',
                                'what you type here is sent to Apple',
                                key: const ValueKey('place-search-apple'),
                              ),
                              if (_appleWaiting)
                                _note('Asking Apple Maps…')
                              else if (_appleHits.isEmpty)
                                _note(_ctl.text.trim().length < 2
                                    ? 'Type at least two letters'
                                    : 'No suggestions from Apple Maps')
                              else
                                for (final s in _appleHits)
                                  _row(
                                    Icons.place_outlined,
                                    s.title,
                                    _resolving == s.title ? 'finding it…' : s.subtitle,
                                    () => _pickApple(s),
                                  ),
                            ],
                            if (_osm) ...[
                              const Divider(height: 14, color: _border),
                              _section(
                                'OPENSTREETMAP',
                                'what you type here is sent to OpenStreetMap search',
                                key: const ValueKey('place-search-osm'),
                              ),
                              if (_osmWaiting)
                                _note(_osmFull
                                    ? 'Searching OpenStreetMap…'
                                    : 'Asking OpenStreetMap…')
                              else if (_ctl.text.trim().length < 2)
                                _note('Type at least two letters')
                              else if (_osmHits.isEmpty)
                                _note(_osmFull
                                    ? 'Nothing found on OpenStreetMap, or no connection'
                                    : 'No suggestions yet - press Enter to search OpenStreetMap fully')
                              else ...[
                                for (final p in _osmHits)
                                  _row(
                                    Icons.place_outlined,
                                    p.title,
                                    p.subtitle,
                                    () => _pick(p.lat, p.lon, p.title),
                                  ),
                                if (!_osmFull)
                                  _note('Not here? Press Enter to search OpenStreetMap fully'),
                              ],
                              _note('Search data © OpenStreetMap contributors'),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
            child: TextField(
              key: const ValueKey('place-search'),
              controller: _ctl,
              focusNode: _focus,
              groupId: _tapGroup,
              onChanged: _changed,
              onSubmitted: _submitted,
              // OpenStreetMap: Enter searches, so the list must stay open
              onEditingComplete: _osm ? () {} : null,
              textInputAction: TextInputAction.search,
              style: const TextStyle(color: _text, fontSize: 14),
              decoration: InputDecoration(
                filled: true,
                fillColor: _surface,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                enabledBorder: OutlineInputBorder(
                  borderRadius: borderRadius,
                  borderSide: const BorderSide(color: _border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: borderRadius,
                  borderSide: const BorderSide(color: _teal, width: 1.3),
                ),
                border: OutlineInputBorder(
                  borderRadius: borderRadius,
                  borderSide: const BorderSide(color: _border),
                ),
                prefixIcon: const Icon(Icons.search, size: 18, color: _dim),
                hintText: 'Find a street, square or place',
                hintStyle: const TextStyle(color: _dim, fontSize: 13),
                isDense: true,
                suffixIcon: _ctl.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close, size: 16, color: _dim),
                        onPressed: () {
                          _ctl.clear();
                          _changed('');
                        },
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _section(String title, String sub, {Key? key}) => Padding(
        key: key,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 10.5,
                  letterSpacing: 1.3,
                  fontFamily: 'IBMPlexMono',
                  color: _teal)),
          Text(sub, style: const TextStyle(fontSize: 11, color: _dim)),
        ]),
      );

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        child: Text(text, style: const TextStyle(fontSize: 12, color: _dim)),
      );

  Widget _row(IconData icon, String title, String sub, VoidCallback onTap) =>
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(children: [
            Icon(icon, size: 16, color: _dim),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, color: _text)),
                    if (sub.isNotEmpty)
                      Text(sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: _dim)),
                  ]),
            ),
          ]),
        ),
      );
}
