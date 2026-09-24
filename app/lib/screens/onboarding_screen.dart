// First-run explainer (mockup 08): plain words before any jargon.

import 'package:flutter/material.dart';

import 'breakpoints.dart';

const _bg = Color(0xFF10141A);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);

class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) =>
              isWide(c) ? _wide(context) : _compact(context),
        ),
      ),
    );
  }

  /// Phone: one column. Where the screen has room it looks as it always
  /// did — the text centred by the two Spacers, the button at the foot. Where
  /// it does not (a small phone, large text), the page scrolls instead of
  /// overflowing: the column is at least the screen's height, and grows past
  /// it when its content needs to.
  Widget _compact(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: LayoutBuilder(
            builder: (context, c) => SingleChildScrollView(
              key: const ValueKey('onboarding-scroll'),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: c.maxHeight),
                child: IntrinsicHeight(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Spacer(),
                          _headline(),
                          const SizedBox(height: 12),
                          _intro(),
                          const SizedBox(height: 28),
                          ..._rows(),
                          const Spacer(),
                          _start(context, width: double.infinity),
                        ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  /// Tablet and desktop (P23): the headline and the button on one side, the
  /// four explanations on the other, each column kept to a reading measure.
  Widget _wide(BuildContext context) => Center(
        child: ConstrainedBox(
          key: const ValueKey('onboarding-columns'),
          constraints: const BoxConstraints(maxWidth: 2 * readingWidth + 56),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _headline(),
                      const SizedBox(height: 12),
                      _intro(),
                      const SizedBox(height: 32),
                      _start(context, width: 320),
                    ]),
              ),
              const SizedBox(width: 56),
              Expanded(
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _rows()),
              ),
            ]),
          ),
        ),
      );

  Widget _headline() => const Text('See how your streets really connect',
      style: TextStyle(
          fontSize: 30, fontWeight: FontWeight.w600, color: _text, height: 1.15));

  Widget _intro() => const Text(
      'Space syntax analysis — the method used in urban research and planning practice — computed entirely on your device.',
      style: TextStyle(fontSize: 15, color: _dim, height: 1.5));

  List<Widget> _rows() => [
        _row(Icons.location_on, 'Drop a pin anywhere',
            'The street network around it is fetched from OpenStreetMap and cleaned automatically to research standards.'),
        _row(Icons.timeline, 'Two views of every street',
            'NACH finds the streets journeys pass through — the natural routes. NAIN finds the streets easiest to reach — the natural centres.'),
        _row(Icons.radar, 'Nine scales of movement',
            'From a 400 m walk to the whole city — the same streets play different roles at each scale.'),
        _row(Icons.block, 'Model real exclusion',
            'Tap gates onto guardhouses and resident-only exits so the analysis matches the city as it actually works.'),
      ];

  Widget _start(BuildContext context, {required double width}) => SizedBox(
        width: width,
        height: 52,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: _text,
            foregroundColor: _bg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Drop your first pin',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        ),
      );

  Widget _row(IconData icon, String title, String body) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
                color: const Color(0xFF1E252E), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, size: 19, color: const Color(0xFFB8C2CE)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 15.5, fontWeight: FontWeight.w600, color: _text)),
              const SizedBox(height: 3),
              Text(body, style: const TextStyle(fontSize: 13.5, color: _dim, height: 1.5)),
            ]),
          ),
        ]),
      );
}
