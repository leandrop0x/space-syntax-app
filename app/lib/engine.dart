// FFI bridge to ss-core (Rust). JSON in / JSON out via ss_run_study.
// The engine runs in a background isolate so the UI never blocks.

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

typedef _RunNative = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _FreeDart = void Function(Pointer<Utf8>);

/// Locations tried in order for the engine library (dev then bundled).
List<String> _libCandidates() {
  const name = 'libss_ffi.dylib';
  return [
    // dev: repo checkout relative to the app bundle's cwd
    '../core/target/release/$name',
    '${Directory.current.path}/../core/target/release/$name',
    '/Users/lrplocalai/Dropbox/LRP48GBMiniWorking/space-syntax-app/core/target/release/$name',
    name, // bundled / loader path
  ];
}

DynamicLibrary _open() {
  // iOS: libss_ffi.a is statically linked into the Runner binary.
  if (Platform.isIOS) {
    return DynamicLibrary.process();
  }
  for (final p in _libCandidates()) {
    try {
      return DynamicLibrary.open(p);
    } catch (_) {}
  }
  throw StateError('ss_ffi library not found — build core with: cargo build --release -p ss-ffi');
}

String _runSync(String configJson, String extractJson) {
  final lib = _open();
  final run = lib.lookupFunction<_RunNative, _RunNative>('ss_run_study');
  final free = lib.lookupFunction<_FreeNative, _FreeDart>('ss_free_string');
  final cfg = configJson.toNativeUtf8();
  final ext = extractJson.toNativeUtf8();
  try {
    final out = run(cfg, ext);
    final s = out.toDartString();
    free(out);
    return s;
  } finally {
    malloc.free(cfg);
    malloc.free(ext);
  }
}

/// Run the full study pipeline off the UI thread.
Future<String> runStudy(String configJson, String extractJson) {
  return Isolate.run(() => _runSync(configJson, extractJson));
}
