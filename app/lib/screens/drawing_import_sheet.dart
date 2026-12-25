// v1.4a: GeoJSON / ASCII DXF Drawing Importer & 2-Point Map Aligner Sheet.
//
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../drawing_import.dart';
import '../pipeline.dart' show NetEdit;

const _bg = Color(0xFF0C1015);
const _panel = Color(0xFF161B22);
const _border = Color(0xFF28303D);
const _teal = Color(0xFF3FB3C6);
const _gold = Color(0xFFF2C94C);
const _text = Color(0xFFE6EDF3);
const _muted = Color(0xFF8B949E);

class DrawingImportResult {
  final List<NetEdit> edits;
  final bool runAsAlternate;
  final String alternateLabel;

  const DrawingImportResult({
    required this.edits,
    required this.runAsAlternate,
    required this.alternateLabel,
  });
}

class DrawingImportSheet extends StatefulWidget {
  final double anchorLat;
  final double anchorLon;

  const DrawingImportSheet({
    super.key,
    required this.anchorLat,
    required this.anchorLon,
  });

  @override
  State<DrawingImportSheet> createState() => _DrawingImportSheetState();
}

class _DrawingImportSheetState extends State<DrawingImportSheet> {
  String? _fileName;
  ImportedDrawing? _drawing;
  String? _error;
  Set<String> _selectedLayers = {};
  ImportedCrs _crs = ImportedCrs.wgs84;
  double _unitToMeters = 1.0; // m=1.0, cm=0.01, mm=0.001, ft=0.3048
  double _rotationDeg = 0.0;
  double _snapM = 12.0;
  bool _clearSite = false;
  bool _runAsAlternate = true;
  final _labelCtrl = TextEditingController(text: 'Imported Masterplan');

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      const group = XTypeGroup(
        label: 'CAD / GIS Drawings',
        extensions: ['geojson', 'json', 'dxf'],
      );
      final xf = await openFile(acceptedTypeGroups: const [group]);
      if (xf == null) return;
      final content = await File(xf.path).readAsString();
      final parsed = parseDrawingFile(xf.name, content);
      if (parsed.paths.isEmpty) {
        setState(() {
          _error = 'No linework (LineString / LINE / LWPOLYLINE) found in ${xf.name}.';
          _drawing = null;
        });
        return;
      }
      setState(() {
        _fileName = xf.name;
        _drawing = parsed;
        _error = null;
        _selectedLayers = parsed.layerCounts.keys.toSet();
        _crs = parsed.detectedCrs;
        _labelCtrl.text = xf.name.replaceAll(RegExp(r'\.(geojson|json|dxf)$', caseSensitive: false), '');
      });
    } catch (e) {
      setState(() => _error = 'Could not read drawing: $e');
    }
  }

  void _commit() {
    final d = _drawing;
    if (d == null || _selectedLayers.isEmpty) return;
    final edits = drawingToEdits(
      d,
      selectedLayers: _selectedLayers,
      anchorLat: widget.anchorLat,
      anchorLon: widget.anchorLon,
      crsOverride: _crs,
      unitToMeters: _unitToMeters,
      rotationDeg: _rotationDeg,
      snapM: _snapM,
      clearSiteBounds: _clearSite,
    );
    Navigator.pop(
      context,
      DrawingImportResult(
        edits: edits,
        runAsAlternate: _runAsAlternate,
        alternateLabel: _labelCtrl.text.trim().isEmpty
            ? 'Imported Masterplan'
            : _labelCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.84;
    final d = _drawing;
    final selectedCount = d == null
        ? 0
        : d.paths.where((p) => _selectedLayers.contains(p.layer)).length;

    return Container(
      height: h,
      decoration: const BoxDecoration(
        color: _bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        border: Border(top: BorderSide(color: _border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: [
                const Icon(Icons.upload_file, color: _teal, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Import Drawing (GeoJSON / ASCII DXF)',
                    style: TextStyle(
                      color: _text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: _muted, size: 20),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              children: [
                OutlinedButton.icon(
                  onPressed: _pickFile,
                  icon: const Icon(Icons.folder_open, color: _teal),
                  label: Text(
                    _fileName == null
                        ? 'Choose .geojson or .dxf file…'
                        : 'Loaded: $_fileName (${d?.paths.length ?? 0} paths)',
                    style: const TextStyle(color: _text),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: _teal),
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: const TextStyle(color: Color(0xFFE63946), fontSize: 13)),
                ],
                if (d != null) ...[
                  const SizedBox(height: 14),
                  // CRS mode selector
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _panel,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'COORDINATE SYSTEM',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('Georeferenced WGS84'),
                              selected: _crs == ImportedCrs.wgs84,
                              onSelected: (_) => setState(() => _crs = ImportedCrs.wgs84),
                            ),
                            ChoiceChip(
                              label: const Text('Local CAD (0,0) → Place at Pin'),
                              selected: _crs == ImportedCrs.localCad,
                              onSelected: (_) => setState(() => _crs = ImportedCrs.localCad),
                            ),
                          ],
                        ),
                        if (_crs == ImportedCrs.localCad) ...[
                          const SizedBox(height: 10),
                          const Text(
                            'CAD Drawing Units',
                            style: TextStyle(color: _muted, fontSize: 12),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final u in const [
                                (1.0, 'Metres (m)'),
                                (0.01, 'Centimetres (cm)'),
                                (0.001, 'Millimetres (mm)'),
                                (0.3048, 'Feet (ft)'),
                              ])
                                ChoiceChip(
                                  label: Text(u.$2),
                                  selected: _unitToMeters == u.$1,
                                  onSelected: (_) => setState(() => _unitToMeters = u.$1),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const Text('Rotation', style: TextStyle(color: _muted, fontSize: 12)),
                              Expanded(
                                child: Slider(
                                  value: _rotationDeg,
                                  min: -180,
                                  max: 180,
                                  activeColor: _teal,
                                  onChanged: (v) => setState(() => _rotationDeg = v),
                                ),
                              ),
                              SizedBox(
                                width: 48,
                                child: Text(
                                  '${_rotationDeg.round()}°',
                                  style: const TextStyle(
                                    color: _text,
                                    fontFamily: 'IBMPlexMono',
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Layer picker
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _panel,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'LAYERS TO IMPORT AS STREETS',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final e in d.layerCounts.entries)
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: _teal,
                            value: _selectedLayers.contains(e.key),
                            title: Text(
                              '${e.key} (${e.value} paths)',
                              style: const TextStyle(color: _text, fontSize: 13),
                            ),
                            onChanged: (on) {
                              setState(() {
                                if (on == true) {
                                  _selectedLayers.add(e.key);
                                } else {
                                  _selectedLayers.remove(e.key);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Proposal sanitiser & stitch options
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _panel,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Auto-stitch snap tolerance',
                              style: TextStyle(color: _text, fontSize: 13),
                            ),
                            const Spacer(),
                            Text(
                              '${_snapM.round()} m',
                              style: const TextStyle(
                                color: _gold,
                                fontFamily: 'IBMPlexMono',
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          value: _snapM,
                          min: 2,
                          max: 25,
                          divisions: 23,
                          activeColor: _gold,
                          onChanged: (v) => setState(() => _snapM = v),
                        ),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeThumbColor: _teal,
                          title: const Text(
                            'Clear existing OSM roads inside imported site',
                            style: TextStyle(color: _text, fontSize: 13),
                          ),
                          subtitle: const Text(
                            'Erases interior streets before stitching your proposal into the surrounding buffer',
                            style: TextStyle(color: _muted, fontSize: 11),
                          ),
                          value: _clearSite,
                          onChanged: (v) => setState(() => _clearSite = v),
                        ),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeThumbColor: _teal,
                          title: const Text(
                            'Save & run as a linked Test Alternate (Δ)',
                            style: TextStyle(color: _text, fontSize: 13),
                          ),
                          subtitle: const Text(
                            'Keeps your baseline intact so you can toggle Before / After / Δ immediately',
                            style: TextStyle(color: _muted, fontSize: 11),
                          ),
                          value: _runAsAlternate,
                          onChanged: (v) => setState(() => _runAsAlternate = v),
                        ),
                        if (_runAsAlternate) ...[
                          const SizedBox(height: 8),
                          TextField(
                            controller: _labelCtrl,
                            style: const TextStyle(color: _text, fontSize: 13),
                            decoration: const InputDecoration(
                              labelText: 'Alternate Name',
                              labelStyle: TextStyle(color: _muted),
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: selectedCount > 0 ? _commit : null,
                icon: const Icon(Icons.auto_fix_high),
                label: Text(
                  _runAsAlternate
                      ? 'Import $selectedCount Street(s) & Run Alternate (Δ)'
                      : 'Import $selectedCount Street(s) into Study',
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: _teal,
                  foregroundColor: _bg,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
