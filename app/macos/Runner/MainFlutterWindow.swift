import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var cloudChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let messenger = flutterViewController.engine.binaryMessenger
    registerCloudChannel(messenger)
    registerDeviceBudgetChannel(messenger)

    super.awakeFromNib()
  }

  /// Pins and corrections across the owner's own devices — the same iCloud
  /// key-value channel as iOS (AppDelegate.swift there), byte-for-byte the
  /// same keys, so a pin dropped on the phone appears in this library and
  /// vice versa. Results still travel by Send/Import; only the ~2 KB study
  /// descriptions live here. Requires the app to be signed with a
  /// provisioning profile carrying the kvstore entitlement (Developer ID —
  /// ad-hoc signatures cannot hold iCloud entitlements on macOS).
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

  @objc private func cloudChangedExternally(_ note: Notification) {
    cloudChannel?.invokeMethod("changed", arguments: nil)
  }

  /// Device memory budget. macOS has no jetsam headroom call; physical RAM
  /// minus a safety floor is honest here — the machine swaps rather than
  /// kills, so "available" means "comfortable", not "or else".
  private func registerDeviceBudgetChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dev.leandrop0x.foreground/device", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "budget":
        let physical = Int(ProcessInfo.processInfo.physicalMemory)
        // On macOS the binding limit for a long run is usually not RAM but
        // FREE DISK: swap is a file, and when it cannot grow the system
        // starts killing. That is what ended the owner's 10 km LA run.
        var free = 0
        let url = URL(fileURLWithPath: NSHomeDirectory())
        if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let f = v.volumeAvailableCapacityForImportantUsage {
          free = Int(truncatingIfNeeded: f)
        }
        result([
          "available_bytes": max(0, physical * 6 / 10),
          "physical_bytes": physical,
          "processors": ProcessInfo.processInfo.activeProcessorCount,
          "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled,
          "disk_free_bytes": free,
        ])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
