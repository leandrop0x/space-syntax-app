// §8: iOS 26 continued-processing legs for an analysis started in the
// foreground (docs/ux-round-2026-09-18.md §8). iOS suspends a backgrounded
// app and then kills it; no general "compute in the background" mode
// exists, and the classic tricks (audio, location, VoIP) are App Store
// rejections for work that is not actually any of those things.
// BGContinuedProcessingTask is the sanctioned path for exactly this shape
// of work: finite, started by an explicit tap, progress-reporting.
//
// The actual computation is NOT started from here — it already runs as
// ordinary Dart/Flutter execution (StudyRun's chunk loop, ios/Runner/
// AppDelegate.swift's own doc comment says the same thing from the native
// side). This is only the lifeline the system grants to keep that process
// alive past backgrounding, asked for once when the work that might need
// it starts, and released once it no longer does.
//
// Every call here is a safe no-op off iOS, and on iOS below the floor this
// app still supports (15) the native side's own #available guard answers
// immediately without doing anything — the app already checkpoints every
// chunk while backgrounded regardless (P9/C1), it just does not get to run
// as long once backgrounded without this. The deployment floor stays iOS
// 15; nothing here changes what runs on it.
//
// NOT YET MEASURED on a real device — see docs/HANDOFF.md §0a. The 3-second
// grace window in AppDelegate.swift's expirationHandler, in particular, is
// a guess pending that measurement, not a number from Apple's documentation
// (which does not publish one).

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class ContinuedProcessing {
  static const _channel = MethodChannel('dev.leandrop0x.foreground/bgtask');
  static bool _handlerSet = false;

  /// Fires when the OS's grace window for a background leg is ending.
  /// StudyRun wires this to requestStop() — see pipeline.dart's _analyse().
  static void Function()? onExpiring;

  static void _ensureHandler() {
    if (_handlerSet) return;
    _handlerSet = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'expiring') onExpiring?.call();
      return null;
    });
  }

  /// Ask iOS for the lifeline. Call once, when the foreground work that
  /// might need it starts — asking only after the app is already
  /// backgrounded is too late, since the request itself must come from an
  /// explicit user action still in the foreground.
  static Future<void> start({required String title, String subtitle = ''}) async {
    if (!Platform.isIOS) return;
    _ensureHandler();
    try {
      await _channel
          .invokeMethod('start', {'title': title, 'subtitle': subtitle});
    } catch (_) {
      // No lifeline granted (below iOS 26, the system declined, or
      // anything else) — the run still checkpoints every chunk while
      // backgrounded, it just will not survive being backgrounded as long.
      // Not worth surfacing to the analyst: the run is not broken, only
      // less protected than it could be.
    }
  }

  /// For the system's own progress UI. Cheap to call every chunk — a no-op
  /// off iOS or without a granted lifeline.
  static void progress(int done, int total, {String? subtitle}) {
    if (!Platform.isIOS) return;
    unawaited(_channel.invokeMethod('progress', {
      'done': done,
      'total': total,
      'subtitle': ?subtitle,
    }));
  }

  /// The work reached a stopping point — finished, errored, or the analyst
  /// pressed Stop — release the lifeline. [success] is what it tells iOS,
  /// not a claim about the study: even a stop-and-checkpoint is a success
  /// from the system's point of view, since nothing was lost.
  static Future<void> stop({bool success = true}) async {
    if (!Platform.isIOS) return;
    try {
      await _channel.invokeMethod('stop', {'success': success});
    } catch (_) {}
  }
}
