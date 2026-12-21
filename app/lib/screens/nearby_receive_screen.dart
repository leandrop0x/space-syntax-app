// P35: the receiver's screen - scan the QR (or type the code), download,
// then hand the file to importFile. Pops with the ImportResult.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../nearby.dart';
import '../transfer.dart';

const _bg = Color(0xFF10141A);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _amber = Color(0xFFE8A28A);

class NearbyReceiveScreen extends StatefulWidget {
  final String docs;
  const NearbyReceiveScreen({super.key, required this.docs});

  @override
  State<NearbyReceiveScreen> createState() => _NearbyReceiveScreenState();
}

class _NearbyReceiveScreenState extends State<NearbyReceiveScreen> {
  static bool get _hasCameraScanner =>
      Platform.isIOS || Platform.isAndroid || Platform.isMacOS;
  final _ctl = TextEditingController();
  late final MobileScannerController? _scanner = _hasCameraScanner
      ? MobileScannerController(
          formats: const [BarcodeFormat.qrCode], autoStart: true)
      : null;
  late bool _typing = !_hasCameraScanner;
  bool _busy = false;
  String? _msg;
  int _got = 0;
  int? _total;
  NearbyCancel? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    _ctl.dispose();
    _scanner?.dispose();
    super.dispose();
  }

  void _scanSafe(Future<void> Function()? f) {
    f?.call().catchError((_) {});
  }

  Future<void> _go(String text) async {
    if (_busy) return;
    final offer = parseOffer(text);
    if (offer == null) {
      setState(() => _msg = 'That is not a code from this app.');
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
      _got = 0;
      _total = offer.size;
    });
    _scanSafe(_scanner?.stop);
    final cancel = _cancel = NearbyCancel();
    final tmp = '${widget.docs}/.nearby_${DateTime.now().millisecondsSinceEpoch}.zip';
    try {
      final f = await receiveNearby(offer, tmp, cancel: cancel,
          onProgress: (g, t) {
        if (mounted) {
          setState(() {
            _got = g;
            _total = t;
          });
        }
      });
      final res = await importFile(widget.docs, f.path);
      if (f.existsSync()) f.deleteSync();
      if (mounted) Navigator.of(context).pop(res);
    } on NearbyException catch (e) {
      if (!mounted) return;
      if (cancel.cancelled) {
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        _busy = false;
        _msg = e.message;
      });
      if (!_typing) _scanSafe(_scanner?.start);
    } catch (e) {
      try {
        if (File(tmp).existsSync()) File(tmp).deleteSync();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msg = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        foregroundColor: _text,
        title: const Text(
          'Receive from a nearby device',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 17.5),
        ),
      ),
      body: SafeArea(
        child: _busy
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Receiving the study…',
                        style: TextStyle(color: _text, fontSize: 18)),
                    const SizedBox(height: 16),
                    LinearProgressIndicator(
                        value: _total != null && _total! > 0 ? _got / _total! : null),
                    const SizedBox(height: 6),
                    Text(
                        _total == null
                            ? '${(_got / 1048576).toStringAsFixed(1)} MB'
                            : '${(_got / 1048576).toStringAsFixed(1)} of '
                                '${(_total! / 1048576).toStringAsFixed(1)} MB',
                        style: const TextStyle(color: _dim, fontSize: 13)),
                    const SizedBox(height: 16),
                    OutlinedButton(
                        onPressed: () => _cancel?.cancel(),
                        child: const Text('Cancel')),
                  ]),
                ),
              )
            : Column(children: [
                Expanded(
                  child: _typing
                      ? Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(20),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 440),
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    const Text(
                                        'Enter or paste the code shown on the sending device:',
                                        style: TextStyle(color: _dim, fontSize: 13.5)),
                                    const SizedBox(height: 10),
                                    TextField(
                                      controller: _ctl,
                                      autofocus: true,
                                      autocorrect: false,
                                      enableSuggestions: false,
                                      style: const TextStyle(
                                          color: _text,
                                          fontSize: 14,
                                          fontFamily: 'IBMPlexMono'),
                                      decoration: InputDecoration(
                                        filled: true,
                                        fillColor: const Color(0xFF161B22),
                                        hintText: '192.168.1.23:51234 ABCD-EFGH-…',
                                        hintStyle: const TextStyle(
                                            color: _dim, fontSize: 13),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(12),
                                          borderSide: const BorderSide(
                                              color: Color(0xFF232A33)),
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(12),
                                          borderSide: const BorderSide(
                                              color: Color(0xFF232A33)),
                                        ),
                                        suffixIcon: IconButton(
                                          tooltip: 'Paste',
                                          icon: const Icon(Icons.content_paste_rounded,
                                              size: 18, color: _dim),
                                          onPressed: () async {
                                            final clip = await Clipboard.getData(
                                                Clipboard.kTextPlain);
                                            final t = clip?.text?.trim() ?? '';
                                            if (t.isNotEmpty && mounted) {
                                              setState(() => _ctl.text = t);
                                            }
                                          },
                                        ),
                                      ),
                                      onSubmitted: _go,
                                    ),
                                    const SizedBox(height: 12),
                                    SizedBox(
                                      height: 46,
                                      child: FilledButton(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: _text,
                                            foregroundColor: _bg,
                                          ),
                                          onPressed: () => _go(_ctl.text),
                                          child: const Text('Receive',
                                              style: TextStyle(
                                                  fontWeight: FontWeight.w600))),
                                    ),
                                  ]),
                            ),
                          ),
                        )
                      : MobileScanner(
                          controller: _scanner,
                          onDetect: (cap) {
                            for (final b in cap.barcodes) {
                              final v = b.rawValue;
                              if (v != null && NearbyOffer.tryParseQr(v) != null) {
                                _go(v);
                                return;
                              }
                            }
                          },
                          errorBuilder: (_, e) => Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                  'The camera is not available (${e.errorCode.name}). '
                                  'You can type the code instead.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: _dim)),
                            ),
                          ),
                        ),
                ),
                if (_msg != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Text(_msg!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _amber, fontSize: 14)),
                  ),
                if (_hasCameraScanner)
                  TextButton(
                    onPressed: () => setState(() => _typing = !_typing),
                    child: Text(_typing
                        ? 'Scan the QR instead'
                        : 'Type the code instead'),
                  ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text('Both devices must be on the same Wi-Fi or hotspot',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _dim, fontSize: 12)),
                ),
              ]),
      ),
    );
  }
}
