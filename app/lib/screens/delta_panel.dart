// v1.3a: Compact Before / After Delta Comparison Card & Diverging Legend.
//
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';

import '../delta_diff.dart';
import '../models.dart';

const _panel = Color(0xEE161B22);
const _border = Color(0xFF28303D);
const _teal = Color(0xFF3FB3C6);
const _text = Color(0xFFE6EDF3);
const _muted = Color(0xFF8B949E);

class DeltaComparisonCard extends StatefulWidget {
  final DeltaComparison delta;
  final String viewMode; // 'delta' | 'after' | 'before'
  final ValueChanged<String> onViewModeChanged;
  final ValueChanged<SegmentResult> onSelectSegment;
  final VoidCallback onClose;

  const DeltaComparisonCard({
    super.key,
    required this.delta,
    required this.viewMode,
    required this.onViewModeChanged,
    required this.onSelectSegment,
    required this.onClose,
  });

  @override
  State<DeltaComparisonCard> createState() => _DeltaComparisonCardState();
}

class _DeltaComparisonCardState extends State<DeltaComparisonCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.delta;
    return Container(
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _teal.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.compare_arrows, color: _teal, size: 17),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Δ ${d.measureKey}: ${d.alternateName} vs ${d.baselineName}',
                  style: const TextStyle(
                    color: _text,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  color: _muted,
                  size: 18,
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: widget.onClose,
                child: const Icon(Icons.close, color: _muted, size: 16),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // A / Delta / B mode buttons
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _modeChip('before', 'A Before'),
              _modeChip('delta', 'Δ Change'),
              _modeChip('after', 'B After'),
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  '+${d.addedCount} new · -${d.closedCount}',
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 10,
                    fontFamily: 'IBMPlexMono',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Diverging color legend
          Row(
            children: [
              _swatch(const Color(0xFF2563EB), 'Relief'),
              const SizedBox(width: 6),
              _swatch(const Color(0xFF6B7280), '±5%'),
              const SizedBox(width: 6),
              _swatch(const Color(0xFFE63946), 'Gain'),
              const SizedBox(width: 6),
              _swatch(const Color(0xFFF2C94C), 'New'),
            ],
          ),
          if (_expanded) ...[
            const Divider(color: _border, height: 14),
            if (d.topGainers.isNotEmpty) ...[
              const Text(
                'TOP GAINERS',
                style: TextStyle(
                  color: Color(0xFFE63946),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
              for (final g in d.topGainers) _streetRow(g, true),
            ],
            if (d.topRelief.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text(
                'TOP RELIEF (FLOW REDUCTION)',
                style: TextStyle(
                  color: Color(0xFF60A5FA),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
              for (final r in d.topRelief) _streetRow(r, false),
            ],
          ],
        ],
      ),
    );
  }

  Widget _modeChip(String id, String label) {
    final active = widget.viewMode == id;
    return InkWell(
      onTap: () => widget.onViewModeChanged(id),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: active ? _teal : const Color(0xFF21262D),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? const Color(0xFF0C1015) : _text,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _swatch(Color c, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 4,
            decoration: BoxDecoration(
              color: c,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 3),
          Text(label, style: const TextStyle(color: _muted, fontSize: 10)),
        ],
      );

  Widget _streetRow(DeltaSegment item, bool gain) {
    final pct = item.pctChange ?? 0.0;
    final sign = pct >= 0 ? '+' : '';
    return InkWell(
      onTap: () => widget.onSelectSegment(item.segment),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                item.segment.name ?? item.segment.id,
                style: const TextStyle(color: _text, fontSize: 11),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '$sign${pct.toStringAsFixed(1)}%',
              style: TextStyle(
                color: gain ? const Color(0xFFF2994A) : const Color(0xFF60A5FA),
                fontSize: 11,
                fontFamily: 'IBMPlexMono',
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
