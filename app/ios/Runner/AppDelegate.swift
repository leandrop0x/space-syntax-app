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

  private var cloudChannel: FlutterMethodChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerDeviceBudgetChannel(engineBridge.applicationRegistrar.messenger())
    registerCloudChannel(engineBridge.applicationRegistrar.messenger())
  }

  /// Pins and corrections across the owner's own devices (issue #26).
  ///
  /// These are tiny — a pin with its radii and every correction made to it is
  /// about two kilobytes — so they go in the iCloud key-value store rather than
  /// a document container: no files to reconcile, no quota to speak of, and iOS
  /// handles the syncing. The 1 MB / 1024-key budget holds several hundred
  /// studies, which is far past what this app will hold on a phone.
  ///
  /// Results are deliberately NOT synced here. A study payload is 25-100 MB and
  /// belongs to the device that computed it; what travels is enough to open the
  /// same study anywhere and re-run it.
  private func registerCloudChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dev.leandrop0x.foreground/cloud", binaryMessenger: messenger)
    cloudChannel = channel

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(cloudChangedExternally(_:)),
      name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
      object: NSUbiquitousKeyValueStore.default)

    channel.setMethodCallHandler { call, result in
      let store = NSUbiquitousKeyValueStore.default
      switch call.method {
      case "available":
        // No iCloud account, or the user turned iCloud Drive off for this app.
        // Not an error: the app simply stays local.
        result(FileManager.default.ubiquityIdentityToken != nil)

      case "get":
        store.synchronize()
        var out: [String: String] = [:]
        for (k, v) in store.dictionaryRepresentation {
          if k.hasPrefix("study:"), let s = v as? String { out[k] = s }
        }
        result(out)

      case "put":
        guard let args = call.arguments as? [String: Any],
              let key = args["key"] as? String,
              let value = args["value"] as? String else {
          result(FlutterError(code: "bad_args", message: "key and value required",
                              details: nil))
          return
        }
        // A single key is capped at 1 MB; refuse rather than silently truncate.
        if value.utf8.count > 900_000 {
          result(FlutterError(code: "too_big",
                              message: "entry exceeds the key-value store limit",
                              details: nil))
          return
        }
        store.set(value, forKey: key)
        result(store.synchronize())

      case "remove":
        guard let args = call.arguments as? [String: Any],
              let key = args["key"] as? String else {
          result(FlutterError(code: "bad_args", message: "key required", details: nil))
          return
        }
        store.removeObject(forKey: key)
        result(store.synchronize())

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Another device changed something: tell Dart so the library can refresh.
  @objc private func cloudChangedExternally(_ note: Notification) {
    cloudChannel?.invokeMethod("changed", arguments: nil)
  }

  /// Free space where the app writes. A study of metropolitan size needs
  /// hundreds of MB for its own payload, and on a desktop the free disk is
  /// also the ceiling on swap — which is what actually ended the owner's
  /// 10 km run, not the RAM.
  static func diskFree() -> Int {
    let url = URL(fileURLWithPath: NSHomeDirectory())
    if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
       let free = v.volumeAvailableCapacityForImportantUsage {
      return Int(truncatingIfNeeded: free)
    }
    return 0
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
          "disk_free_bytes": Self.diskFree(),
        ])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
