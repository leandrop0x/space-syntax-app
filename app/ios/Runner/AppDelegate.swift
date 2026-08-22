import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerDeviceBudgetChannel(engineBridge.applicationRegistrar.messenger())
  }

  /// Device memory budget (owner request 2026-08-22): analyses must be sized
  /// against what THIS device can actually hold, not a guess. iOS gives an
  /// app its remaining jetsam headroom via os_proc_available_memory(); that,
  /// plus physical RAM, is what the app needs to decide whether a study is
  /// safe, tight or impossible here.
  private func registerDeviceBudgetChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dev.leandrop0x.foreground/device", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "budget":
        var available = 0
        if #available(iOS 13.0, *) {
          available = os_proc_available_memory()
        }
        result([
          "available_bytes": available,
          "physical_bytes": Int(ProcessInfo.processInfo.physicalMemory),
          "processors": ProcessInfo.processInfo.activeProcessorCount,
          "thermal": ProcessInfo.processInfo.thermalState.rawValue,
          "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled,
        ])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
