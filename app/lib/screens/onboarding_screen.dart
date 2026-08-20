// First-run explainer (mockup 08): plain words before any jargon.

import 'package:flutter/material.dart';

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
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Spacer(),
                const Text('See how your streets really connect',
                    style: TextStyle(
                        fontSize: 30, fontWeight: FontWeight.w600, color: _text, height: 1.15)),
                const SizedBox(height: 12),
                const Text(
                    'Space syntax analysis — the method used in urban research and planning practice — computed entirely on your device.',
                    style: TextStyle(fontSize: 15, color: _dim, height: 1.5)),
                const SizedBox(height: 28),
                _row(Icons.location_on, 'Drop a pin anywhere',
                    'The street network around it is fetched from OpenStreetMap and cleaned automatically to research standards.'),
                _row(Icons.timeline, 'Two views of every street',
                    'NACH finds the streets journeys pass through — the natural routes. NAIN finds the streets easiest to reach — the natural centres.'),
                _row(Icons.radar, 'Nine scales of movement',
                    'From a 400 m walk to the whole city — the same streets play different roles at each scale.'),
                _row(Icons.block, 'Model real exclusion',
                    'Tap gates onto guardhouses and resident-only exits so the analysis matches the city as it actually works.'),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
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
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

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
