import Cocoa
import FlutterMacOS
import MapKit
import Security

class MainFlutterWindow: NSWindow {
  private var cloudChannel: FlutterMethodChannel?
  private var placeSearch: PlaceSearchChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let messenger = flutterViewController.engine.binaryMessenger
    registerCloudChannel(messenger)
    registerDeviceBudgetChannel(messenger)
    registerWindowChannel(messenger)
    placeSearch = PlaceSearchChannel(messenger: messenger)

    super.awakeFromNib()
  }

  /// The window title follows the screen: "Makati CBD — Results", "Map
  /// regions" (P12). It never changed before, so nothing on screen said
  /// where you were.
  private func registerWindowChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dev.leandrop0x.foreground/window", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "setTitle":
        if let title = call.arguments as? String {
          self?.title = title
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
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
          // Step 3b: a walkable pin's own key space (`studyw:`) — build ≤39
          // never asks for these, so it never sees a variant it cannot run.
          // P26: a region study's own key space (`studyr:`), likewise —
          // build ≤40 never asks for it, so it never sees a region study.
          if (k.hasPrefix("study:") || k.hasPrefix("studyw:") || k.hasPrefix("studyr:")),
             let s = v as? String { out[k] = s }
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

      case "keychainGet":
        guard let args = call.arguments as? [String: Any],
              let account = args["account"] as? String else {
          result(nil)
          return
        }
        let q: [String: Any] = [
          kSecClass as String: kSecClassGenericPassword,
          kSecAttrService as String: "dev.leandrop0x.foreground.drive",
          kSecAttrAccount as String: account,
          kSecReturnData as String: true,
          kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data,
           let str = String(data: data, encoding: .utf8) {
          result(str)
        } else {
          result(nil)
        }

      case "keychainSet":
        guard let args = call.arguments as? [String: Any],
              let account = args["account"] as? String,
              let value = args["value"] as? String,
              let data = value.data(using: .utf8) else {
          result(false)
          return
        }
        let match: [String: Any] = [
          kSecClass as String: kSecClassGenericPassword,
          kSecAttrService as String: "dev.leandrop0x.foreground.drive",
          kSecAttrAccount as String: account,
        ]
        SecItemDelete(match as CFDictionary)
        var add = match
        add[kSecValueData as String] = data
        result(SecItemAdd(add as CFDictionary, nil) == errSecSuccess)

      case "keychainDelete":
        guard let args = call.arguments as? [String: Any],
              let account = args["account"] as? String else {
          result(true)
          return
        }
        let q: [String: Any] = [
          kSecClass as String: kSecClassGenericPassword,
          kSecAttrService as String: "dev.leandrop0x.foreground.drive",
          kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
        result(true)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @objc private func cloudChangedExternally(_ note: Notification) {
    cloudChannel?.invokeMethod("changed", arguments: nil)
  }

  /// Device memory budget. macOS has no jetsam headroom call, so this reports
  /// what the machine can give a run RIGHT NOW — free, inactive, speculative
  /// and purgeable pages — the way iOS reports its headroom. It used to be a
  /// constant 60% of RAM, which meant the planner never saw another process
  /// eating the machine: on 2026-09-18 two Synology processes held ~40 GB of
  /// a 48 GB mini while the app planned every run as if it had 31.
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
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
          MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
          $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
          }
        }
        var available = physical * 6 / 10 // the old constant, kept as the fallback
        if kr == KERN_SUCCESS {
          let pages = Int(stats.free_count) + Int(stats.inactive_count)
            + Int(stats.speculative_count) + Int(stats.purgeable_count)
          available = min(pages * Int(vm_kernel_page_size), physical * 9 / 10)
        }
        result([
          "available_bytes": max(0, available),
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

/// P24: Apple's map search, for places not in any downloaded map. The app's
/// own search (place_index.dart) always runs first, on the device; this is the
/// section below it, and it is the only part of search that leaves the device
/// — what the analyst types, with the area the map is showing so suggestions
/// are nearby ones, goes to Apple. The privacy policy says so. Nothing is sent
/// until something is typed into the search field.
///
/// dev.leandrop0x.foreground/search:
///   available            -> true (the channel's presence is the answer)
///   complete {query, lat?, lon?, spanM?}
///                        -> [{i, title, subtitle}] from MKLocalSearchCompleter;
///                           a newer query answers the older one with []
///   resolve {i}          -> {name, lat, lon} for suggestion i of the last
///                           answer, via MKLocalSearch; null if not found
final class PlaceSearchChannel: NSObject, MKLocalSearchCompleterDelegate {
  private let completer = MKLocalSearchCompleter()
  private var pending: FlutterResult?
  private var lastResults: [MKLocalSearchCompletion] = []
  private var activeSearch: MKLocalSearch?
  private var seq = 0

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    completer.delegate = self
    completer.resultTypes = [.address, .pointOfInterest]
    let channel = FlutterMethodChannel(
      name: "dev.leandrop0x.foreground/search", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "available":
        result(true)
      case "complete":
        self.complete(args, result)
      case "resolve":
        self.resolve(args, result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func finish(_ value: Any?) {
    let r = pending
    pending = nil
    r?(value)
  }

  private func answer(_ results: [MKLocalSearchCompletion]) -> [[String: Any]] {
    return results.prefix(8).enumerated().map { item in
      ["i": item.offset, "title": item.element.title, "subtitle": item.element.subtitle]
    }
  }

  private func complete(_ args: [String: Any], _ result: @escaping FlutterResult) {
    finish([[String: Any]]()) // a newer query supersedes the one still waiting
    let q = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard q.count >= 2 else {
      result([[String: Any]]())
      return
    }
    if let lat = args["lat"] as? Double, let lon = args["lon"] as? Double {
      let span = (args["spanM"] as? Double) ?? 50_000
      completer.region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
        latitudinalMeters: span, longitudinalMeters: span)
    }
    if q == completer.queryFragment && !completer.results.isEmpty {
      // the completer does not call back for an unchanged fragment
      lastResults = completer.results
      result(answer(lastResults))
      return
    }
    pending = result
    seq += 1
    let mine = seq
    completer.queryFragment = q
    // never leave the Dart side waiting: no answer in 6 s is an empty one
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
      guard let self = self, self.seq == mine, self.pending != nil else { return }
      self.finish([[String: Any]]())
    }
  }

  func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
    lastResults = completer.results
    finish(answer(lastResults))
  }

  func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
    finish([[String: Any]]())
  }

  private func resolve(_ args: [String: Any], _ result: @escaping FlutterResult) {
    guard let i = args["i"] as? Int, i >= 0, i < lastResults.count else {
      result(nil)
      return
    }
    let chosen = lastResults[i]
    let search = MKLocalSearch(request: MKLocalSearch.Request(completion: chosen))
    activeSearch = search
    search.start { [weak self] response, _ in
      self?.activeSearch = nil
      guard let item = response?.mapItems.first else {
        result(nil)
        return
      }
      let c = Self.coordinate(of: item)
      result(["name": item.name ?? chosen.title, "lat": c.latitude, "lon": c.longitude])
    }
  }

  private static func coordinate(of item: MKMapItem) -> CLLocationCoordinate2D {
    if #available(iOS 26.0, macOS 26.0, *) {
      return item.location.coordinate
    }
    return item.placemark.coordinate
  }
}
