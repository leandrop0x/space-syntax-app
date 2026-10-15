// P35: the sender's screen - a QR code and a typed code for the other device.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../nearby.dart';
import '../transfer.dart';

const _bg = Color(0xFF10141A);
const _surface = Color(0xFF161B22);
const _text = Color(0xFFEDF1F6);
const _dim = Color(0xFF8B95A3);
const _green = Color(0xFF7BE38B);
const _amber = Color(0xFFE8A28A);

class NearbySendScreen extends StatefulWidget {
  final String docs;
  final String studyId;
  final String? name;
  const NearbySendScreen(
      {super.key, required this.docs, required this.studyId, this.name});

  @override
  State<NearbySendScreen> createState() => _NearbySendScreenState();
}

class _NearbySendScreenState extends State<NearbySendScreen> {
  NearbySender? _sender;
  NearbyOffer? _offer;
  String? _error;
  String _status = 'Preparing the study…';
  int _size = 0;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  Future<void> _begin() async {
    final safe = (widget.name ?? widget.studyId).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final out = '${widget.docs}/study_nearby_$safe.zip';
    try {
      // fail early, before writing a large bundle, when there is no network
      if (await localPrivateAddress() == null) {
        throw const NearbyException('Join a Wi-Fi network or hotspot first.');
      }
      await writeStudyTransfer(
          docs: widget.docs, studyId: widget.studyId, outPath: out);
      final s = await NearbySender.start(File(out));
      if (!mounted) {
        await s.stop();
        return;
      }
      s.state.addListener(_onState);
      setState(() {
        _sender = s;
        _offer = s.offer(name: widget.name);
        _size = s.size;
        _status = 'Waiting for the other device…';
      });
    } catch (e) {
      try {
        final f = File(out);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _onState() {
    final s = _sender;
    if (s == null || !mounted) return;
    switch (s.state.value) {
      case NearbyState.done:
        Navigator.of(context).pop('Study sent.');
      case NearbyState.timedOut:
        Navigator.of(context).pop('Nothing was received in 10 minutes, so sending stopped.');
      case NearbyState.stopped:
        break;
      case NearbyState.sending:
        setState(() => _status = 'Sending…');
      case NearbyState.waiting:
        setState(() => _status = 'Waiting for the other device…');
    }
  }

  @override
  void dispose() {
    _sender?.state.removeListener(_onState);
    _sender?.stop();
    super.dispose();
  }

  String _mb(int b) => '${(b / 1048576).toStringAsFixed(b < 10485760 ? 1 : 0)} MB';

  @override
  Widget build(BuildContext context) {
    final offer = _offer;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        foregroundColor: _text,
        title: const Text('Send to a nearby device'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: _error != null
                  ? Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.wifi_off, color: _amber, size: 40),
                      const SizedBox(height: 12),
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _text, fontSize: 16)),
                    ])
                  : offer == null
                      ? const Column(mainAxisSize: MainAxisSize.min, children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 16),
                          Text('Preparing the study…',
                              style: TextStyle(color: _dim)),
                        ])
                      : Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(widget.name ?? 'Study',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  color: _text,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(_mb(_size),
                              style: const TextStyle(color: _dim, fontSize: 13)),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(12),
                            color: Colors.white,
                            child: QrImageView(
                              data: offer.toQr(),
                              size: 240,
                              errorCorrectionLevel: QrErrorCorrectLevel.M,
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text('No camera? Type this on the other device:',
                              style: TextStyle(color: _dim, fontSize: 13)),
                          const SizedBox(height: 6),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                                color: _surface,
                                borderRadius: BorderRadius.circular(8)),
                            child: SelectableText(offer.toTyped(),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: _text,
                                    fontSize: 15,
                                    fontFamily: 'Menlo',
                                    fontFamilyFallback: ['monospace'],
                                    height: 1.5)),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                              'Both devices must be on the same Wi-Fi or hotspot',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: _green, fontSize: 14)),
                          const SizedBox(height: 16),
                          ValueListenableBuilder<int>(
                            valueListenable: _sender!.progress,
                            builder: (_, sent, _) => Column(children: [
                              LinearProgressIndicator(
                                  value: _sender!.state.value == NearbyState.sending &&
                                          _size > 0
                                      ? sent / _size
                                      : 0),
                              const SizedBox(height: 6),
                              Text(_status,
                                  style: const TextStyle(color: _dim, fontSize: 13)),
                            ]),
                          ),
                          const SizedBox(height: 16),
                          OutlinedButton(
                            onPressed: () async {
                              final nav = Navigator.of(context);
                              await _sender?.stop();
                              nav.pop();
                            },
                            child: const Text('Stop'),
                          ),
                        ]),
            ),
          ),
        ),
      ),
    );
  }
}
