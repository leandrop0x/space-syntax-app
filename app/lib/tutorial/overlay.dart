// P29: the guided layer — one card at a time over the real results screen,
// with an outline round the real control it talks about. It never covers the
// control it points at, and it never blocks the map: card 1 asks for a tap on
// a street, and every other card leaves the screen usable as it is.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'tutorial.dart';

const _card = Color(0xF2161B22);
const _border = Color(0xFF2E3742);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _accent = Color(0xFFE8C06A);

/// What the analyst chose at the end, or on the way.
enum TutorialExit { keep, delete, pin, skip }

class TutorialOverlay extends StatefulWidget {
  final TutorialController ctl;

  /// The results screen's controls, by anchor name (cards.dart).
  final Map<String, GlobalKey> anchors;
  final bool wide;

  /// A line about the guessed street, when the card marks it.
  final String? guessLine;

  /// Card 6's switch between NACH and NAIN, and its label.
  final VoidCallback? onSwitch;
  final String? switchLabel;

  /// A line from the screen for this card (e.g. "12 streets are high in both").
  final String? note;

  final void Function(TutorialExit) onExit;

  const TutorialOverlay({
    super.key,
    required this.ctl,
    required this.anchors,
    required this.wide,
    required this.onExit,
    this.guessLine,
    this.onSwitch,
    this.switchLabel,
    this.note,
  });

  @override
  State<TutorialOverlay> createState() => _TutorialOverlayState();
}

class _TutorialOverlayState extends State<TutorialOverlay> {
  final _self = GlobalKey();
  Rect? _anchor;

  @override
  void initState() {
    super.initState();
    widget.ctl.addListener(_changed);
    _measureSoon();
  }

  @override
  void didUpdateWidget(TutorialOverlay old) {
    super.didUpdateWidget(old);
    if (old.ctl != widget.ctl) {
      old.ctl.removeListener(_changed);
      widget.ctl.addListener(_changed);
    }
    _measureSoon();
  }

  @override
  void dispose() {
    widget.ctl.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
    _measureSoon();
  }

  /// The anchor's rectangle in this layer's coordinates, after layout.
  void _measureSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final r = _measure();
      if (r != _anchor) setState(() => _anchor = r);
    });
  }

  Rect? _measure() {
    final name = widget.ctl.card.anchor;
    if (name == null) return null;
    final box =
        widget.anchors[name]?.currentContext?.findRenderObject() as RenderBox?;
    final me = _self.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || me == null || !box.attached || !box.hasSize) return null;
    final tl = me.globalToLocal(box.localToGlobal(Offset.zero));
    return tl & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final ctl = widget.ctl;
    final a = _anchor;
    return LayoutBuilder(
      key: _self,
      builder: (context, c) {
        final h = c.maxHeight;
        // phone: the card goes to whichever end of the screen the control is
        // not at; the map fills the screen, so a map card goes to the top,
        // clear of the bottom bar
        final atTop =
            ctl.card.anchor == 'map' || (a != null && a.center.dy > h / 2);
        final panel = _panel(
          context,
          maxHeight: widget.wide ? h * 0.7 : h * 0.46,
        );
        return Stack(
          children: [
            if (a != null && ctl.card.anchor != 'map')
              Positioned.fromRect(
                rect: a.inflate(5),
                child: IgnorePointer(
                  child: Container(
                    key: const ValueKey('tutorial-highlight'),
                    decoration: BoxDecoration(
                      border: Border.all(color: _accent, width: 2),
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            if (widget.wide)
              Positioned(
                right: 16,
                bottom: 16,
                width: math.min(420.0, math.max(260.0, c.maxWidth - 32)),
                child: panel,
              )
            else if (atTop)
              Positioned(
                left: 10,
                right: 10,
                top: MediaQuery.of(context).padding.top + 6,
                child: panel,
              )
            else
              Positioned(
                left: 10,
                right: 10,
                bottom: MediaQuery.of(context).padding.bottom + 70,
                child: panel,
              ),
          ],
        );
      },
    );
  }

  Widget _panel(BuildContext context, {required double maxHeight}) {
    final ctl = widget.ctl;
    final card = ctl.card;
    final end = card.screen.end && !ctl.onOptional;
    return Material(
      color: Colors.transparent,
      child: Container(
        key: const ValueKey('tutorial-card'),
        constraints: BoxConstraints(maxHeight: maxHeight),
        padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
        decoration: BoxDecoration(
          color: _card,
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    ctl.progress,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: _dim,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('tutorial-skip'),
                  onPressed: () => widget.onExit(TutorialExit.skip),
                  child: const Text(
                    'Skip tutorial',
                    style: TextStyle(fontSize: 12.5, color: _dim),
                  ),
                ),
              ],
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(right: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card.title,
                      key: const ValueKey('tutorial-title'),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: _text,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      card.body,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: _text,
                        height: 1.45,
                      ),
                    ),
                    if (card.source != null) ...[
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
                    if (card.question != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        card.question!,
                        key: const ValueKey('tutorial-question'),
                        style: const TextStyle(
                          fontSize: 14,
                          color: _accent,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                        ),
                      ),
                    ],
                    if (widget.guessLine != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        widget.guessLine!,
                        key: const ValueKey('tutorial-guess'),
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF6FD3E0),
                        ),
                      ),
                    ],
                    if (widget.note != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        widget.note!,
                        key: const ValueKey('tutorial-note'),
                        style: const TextStyle(fontSize: 12.5, color: _dim),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            if (end) _endChoices() else _steps(),
          ],
        ),
      ),
    );
  }

  Widget _steps() {
    final ctl = widget.ctl;
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 4,
        children: [
          if (widget.onSwitch != null)
            OutlinedButton(
              key: const ValueKey('tutorial-switch'),
              onPressed: widget.onSwitch,
              style: OutlinedButton.styleFrom(
                foregroundColor: _text,
                side: const BorderSide(color: _border),
              ),
              child: Text(widget.switchLabel ?? 'Switch'),
            ),
          if (!ctl.isFirst)
            TextButton(
              key: const ValueKey('tutorial-back'),
              onPressed: ctl.back,
              child: const Text('Back', style: TextStyle(color: _dim)),
            ),
          FilledButton(
            key: const ValueKey('tutorial-next'),
            onPressed: ctl.next,
            style: FilledButton.styleFrom(
              backgroundColor: _text,
              foregroundColor: const Color(0xFF10141A),
            ),
            child: Text(ctl.onOptional ? 'Back to the end' : 'Next'),
          ),
        ],
      ),
    );
  }

  Widget _endChoices() {
    final ctl = widget.ctl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 2,
          children: [
            TextButton(
              key: const ValueKey('tutorial-back'),
              onPressed: ctl.back,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              child: const Text('Back', style: TextStyle(color: _dim)),
            ),
            if (ctl.hasMore)
              TextButton(
                key: const ValueKey('tutorial-more'),
                onPressed: ctl.more,
                style:
                    TextButton.styleFrom(visualDensity: VisualDensity.compact),
                child: const Text(
                  'One more idea',
                  style: TextStyle(color: _accent),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 6,
          children: [
            if (ctl.canDelete)
              OutlinedButton(
                key: const ValueKey('tutorial-delete'),
                onPressed: () => widget.onExit(TutorialExit.delete),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFE8A28A),
                  side: const BorderSide(color: _border),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Delete it'),
              ),
            OutlinedButton(
              key: const ValueKey('tutorial-keep'),
              onPressed: () => widget.onExit(TutorialExit.keep),
              style: OutlinedButton.styleFrom(
                foregroundColor: _text,
                side: const BorderSide(color: _border),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('Keep this study'),
            ),
            FilledButton(
              key: const ValueKey('tutorial-pin'),
              onPressed: () => widget.onExit(TutorialExit.pin),
              style: FilledButton.styleFrom(
                backgroundColor: _text,
                foregroundColor: const Color(0xFF10141A),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('Drop your own pin'),
            ),
          ],
        ),
      ],
    );
  }
}
