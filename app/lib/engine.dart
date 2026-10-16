// FFI bridge to ss-core (Rust). JSON in / JSON out via ss_run_study.
// The engine runs in a background isolate so the UI never blocks.

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

typedef _RunNative = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _Arg1Native = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _Arg0Native = Pointer<Utf8> Function();
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _FreeDart = void Function(Pointer<Utf8>);

/// Locations tried in order for the engine library (bundled then dev).
List<String> _libCandidates() {
  // Android packages the engine as a .so per ABI in jniLibs; the dynamic
  // loader finds it by bare name, so that is the whole search there.
  if (Platform.isAndroid) return ['libss_ffi.so'];
  const name = 'libss_ffi.dylib';
  // Inside a built .app the dylib lives in Contents/Frameworks, two levels
  // up from the executable (tools/build-macos.sh puts it there).
  final exeDir = File(Platform.resolvedExecutable).parent;
  return [
    '${exeDir.parent.path}/Frameworks/$name',
    // dev: repo checkout relative to the app bundle's cwd
    '../core/target/release/$name',
    '${Directory.current.path}/../core/target/release/$name',
    '${Platform.environment['HOME'] ?? ''}/Dropbox/LRP48GBMiniWorking/space-syntax-app/core/target/release/$name',
    name, // loader path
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

String _call2Sync(String name, String a, String b) {
  final lib = _open();
  final f = lib.lookupFunction<_RunNative, _RunNative>(name);
  final free = lib.lookupFunction<_FreeNative, _FreeDart>('ss_free_string');
  final pa = a.toNativeUtf8();
  final pb = b.toNativeUtf8();
  try {
    final out = f(pa, pb);
    final s = out.toDartString();
    free(out);
    return s;
  } finally {
    malloc.free(pa);
    malloc.free(pb);
  }
}

String _call1Sync(String name, String a) {
  final lib = _open();
  final f = lib.lookupFunction<_Arg1Native, _Arg1Native>(name);
  final free = lib.lookupFunction<_FreeNative, _FreeDart>('ss_free_string');
  final pa = a.toNativeUtf8();
  try {
    final out = f(pa);
    final s = out.toDartString();
    free(out);
    return s;
  } finally {
    malloc.free(pa);
  }
}

String _call0Sync(String name) {
  final lib = _open();
  final f = lib.lookupFunction<_Arg0Native, _Arg0Native>(name);
  final free = lib.lookupFunction<_FreeNative, _FreeDart>('ss_free_string');
  final out = f();
  final s = out.toDartString();
  free(out);
  return s;
}

// Staged pipeline (engine-side session; call in order; free when done).
Future<String> stageLoad(String cfgJson, String extractJson) =>
    Isolate.run(() => _call2Sync('ss_stage_load', cfgJson, extractJson));
Future<String> stageClean() => Isolate.run(() => _call0Sync('ss_stage_clean'));
Future<String> stageAnalyze() => Isolate.run(() => _call0Sync('ss_stage_analyze'));
Future<String> route(String optsJson) =>
    Isolate.run(() => _call1Sync('ss_route', optsJson));
Future<String> stageAnalyzeChunk(String optsJson) =>
    Isolate.run(() => _call1Sync('ss_stage_analyze_chunk', optsJson));
Future<String> stageNormalize(String optsJson) =>
    Isolate.run(() => _call1Sync('ss_stage_normalize', optsJson));
/// Tests only: holds every free back this long before it is sent, standing in
/// for an isolate that starts late under load (test/release_ordering_test.dart).
@visibleForTesting
Duration stageFreeDelay = Duration.zero;

Future<String> stageFree() async {
  if (stageFreeDelay > Duration.zero) await Future<void>.delayed(stageFreeDelay);
  return Isolate.run(() => _call0Sync('ss_stage_free'));
}
