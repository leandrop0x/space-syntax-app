package dev.leandrop0x.foreground

import android.app.ActivityManager
import android.content.Context
import android.os.PowerManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    registerDeviceBudgetChannel(flutterEngine)
  }

  /// Device memory budget — the same contract as iOS and macOS, so the size
  /// pre-flight can size a study against THIS phone rather than a guess.
  /// Android has no jetsam-headroom call; ActivityManager reports what the
  /// system considers available, and a process is killed well before that is
  /// exhausted, so the app's own margins still apply on top.
  private fun registerDeviceBudgetChannel(engine: FlutterEngine) {
    MethodChannel(engine.dartExecutor.binaryMessenger, "dev.leandrop0x.foreground/device")
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "budget" -> {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val info = ActivityManager.MemoryInfo()
            am.getMemoryInfo(info)
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            // A single app may not take everything the system has free; the
            // per-process heap limit is the real ceiling on the Java side and
            // a fair proxy for what the engine can hold natively.
            val perApp = am.largeMemoryClass.toLong() * 1024L * 1024L
            // Long, not Int: a phone's totalMem overflows 32 bits, and the
            // codec carries Long to Dart's int without loss.
            result.success(
              mapOf(
                "available_bytes" to minOf(info.availMem, perApp),
                "physical_bytes" to info.totalMem,
                "processors" to Runtime.getRuntime().availableProcessors(),
                "low_power" to power.isPowerSaveMode,
                // free space where studies are written; a metropolitan study
                // needs hundreds of MB of its own
                "disk_free_bytes" to filesDir.usableSpace,
              )
            )
          }
          else -> result.notImplemented()
        }
      }
  }
}
