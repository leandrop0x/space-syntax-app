import AuthenticationServices
import BackgroundTasks
import Flutter
import MapKit
import Security
import UIKit

/// §8: the identifier registered in Info.plist's BGTaskSchedulerPermittedIdentifiers.
private let continuedProcessingId = "dev.leandrop0x.foreground.analysis"

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // BGTaskScheduler requires registration before this method returns —
    // earlier and stricter than ordinary Flutter plugin setup, which is why
    // this lives here rather than in didInitializeImplicitFlutterEngine.
    if #available(iOS 26.0, *) {
      BGTaskScheduler.shared.register(
        forTaskWithIdentifier: continuedProcessingId, using: DispatchQueue.main
      ) { [weak self] task in
        guard let bgTask = task as? BGContinuedProcessingTask else { return }
        self?.handleContinuedProcessing(bgTask)
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private var cloudChannel: FlutterMethodChannel?
  private var continuedProcessingChannel: FlutterMethodChannel?
  private var placeSearch: PlaceSearchChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerDeviceBudgetChannel(engineBridge.applicationRegistrar.messenger())
    registerCloudChannel(engineBridge.applicationRegistrar.messenger())
    registerContinuedProcessingChannel(engineBridge.applicationRegistrar.messenger())
    placeSearch = PlaceSearchChannel(messenger: engineBridge.applicationRegistrar.messenger())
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
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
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

      case "webAuth":
        guard let args = call.arguments as? [String: Any],
              let urlStr = args["url"] as? String,
              let url = URL(string: urlStr),
              let scheme = args["callbackScheme"] as? String else {
          result(FlutterError(code: "bad_args", message: "url and callbackScheme required",
                              details: nil))
          return
        }
        self.startWebAuth(url: url, scheme: scheme, result: result)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Another device changed something: tell Dart so the library can refresh.
  @objc private func cloudChangedExternally(_ note: Notification) {
    cloudChannel?.invokeMethod("changed", arguments: nil)
  }

  private var activeAuthSession: ASWebAuthenticationSession?

  private func startWebAuth(url: URL, scheme: String, result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) {
        [weak self] callbackURL, error in
        self?.activeAuthSession = nil
        if let callbackURL = callbackURL {
          result(callbackURL.absoluteString)
        } else if let nsErr = error as NSError?,
                  nsErr.domain == ASWebAuthenticationSessionErrorDomain,
                  nsErr.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
          result(FlutterError(code: "canceled", message: "Cancelled", details: nil))
        } else {
          result(FlutterError(code: "auth_failed",
                              message: error?.localizedDescription ?? "Sign-in failed",
                              details: nil))
        }
      }
      session.presentationContextProvider = self
      session.prefersEphemeralWebBrowserSession = false
      self.activeAuthSession = session
      if !session.start() {
        self.activeAuthSession = nil
        result(FlutterError(code: "auth_failed", message: "Could not start browser sign-in",
                            details: nil))
      }
    }
  }

  /// §8: keeps a foreground-started analysis running when the analyst
  /// backgrounds the app — iOS 26's sanctioned path for exactly this shape
  /// of work (finite, user-started, progress-reporting), never the
  /// audio/location tricks. Untyped storage (`Any?`) so this property can
  /// exist on a deployment target below iOS 26 at all; every access is
  /// still behind `#available`.
  ///
  /// The actual computation is NOT started from this task — it is already
  /// running as ordinary Dart/Flutter execution (StudyRun's chunk loop),
  /// kicked off when the analyst tapped Analyze. This object is only the
  /// lifeline the system grants to keep that process alive past
  /// backgrounding, and the channel through which Dart hears about expiry
  /// and reports progress back onto the system's own UI.
  private var continuedTask: Any?
  /// Cached at "start" — BGContinuedProcessingTask's title is set only
  /// through updateTitle(_:subtitle:), which asks for both strings every
  /// time, so the title has to be remembered here rather than read back.
  private var continuedTaskTitle = "Analysing"

  private func registerContinuedProcessingChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dev.leandrop0x.foreground/bgtask", binaryMessenger: messenger)
    continuedProcessingChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      guard #available(iOS 26.0, *) else {
        // Below the floor (iOS 15) or a platform where this type does not
        // exist at all: every call is a harmless no-op, and the app already
        // checkpoints every chunk while backgrounded regardless (§9/C1).
        result(nil)
        return
      }
      switch call.method {
      case "start":
        let args = call.arguments as? [String: Any]
        let title = (args?["title"] as? String) ?? "Analysing"
        let subtitle = (args?["subtitle"] as? String) ?? ""
        self.continuedTaskTitle = title
        let request = BGContinuedProcessingTaskRequest(
          identifier: continuedProcessingId, title: title, subtitle: subtitle)
        request.strategy = .queue
        do {
          try BGTaskScheduler.shared.submit(request)
        } catch {
          // Not fatal: the run keeps going in the foreground, and still
          // checkpoints every chunk if it does get backgrounded — it just
          // will not survive as long once it is. Tell Dart so it can say so
          // rather than silently promising a lifeline it did not get.
          result(FlutterError(
            code: "submit_failed", message: "\(error)", details: nil))
          return
        }
        result(nil)

      case "progress":
        guard let args = call.arguments as? [String: Any],
              let done = args["done"] as? Int, let total = args["total"] as? Int,
              let task = self.continuedTask as? BGContinuedProcessingTask
        else {
          result(nil)
          return
        }
        task.progress.totalUnitCount = Int64(max(total, 1))
        task.progress.completedUnitCount = Int64(done)
        if let subtitle = args["subtitle"] as? String {
          task.updateTitle(self.continuedTaskTitle, subtitle: subtitle)
        }
        result(nil)

      case "stop":
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: continuedProcessingId)
        if let task = self.continuedTask as? BGContinuedProcessingTask {
          let success = (call.arguments as? [String: Any])?["success"] as? Bool ?? true
          task.setTaskCompleted(success: success)
        }
        self.continuedTask = nil
        result(nil)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @available(iOS 26.0, *)
  private func handleContinuedProcessing(_ task: BGContinuedProcessingTask) {
    continuedTask = task
    // Expiry is normal, not an error (§8's own design rule) — the system's
    // time budget is unpublished and depends on thermal state, battery and
    // memory pressure. Dart's response is requestStop(), which saves at the
    // next chunk boundary (already checkpointing every chunk while
    // backgrounded) rather than mid-chunk, since a chunk already in flight
    // through the FFI cannot be interrupted from here.
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async {
        self?.continuedProcessingChannel?.invokeMethod("expiring", arguments: nil)
      }
      // A bounded grace period, not a wait for Dart's own confirmation:
      // the OS deadline is real and short, and a checkpoint already exists
      // from ordinary backgrounded operation even if this races it.
      DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
        if let still = self?.continuedTask as? BGContinuedProcessingTask, still === task {
          still.setTaskCompleted(success: true)
          self?.continuedTask = nil
        }
      }
    }
    continuedProcessingChannel?.invokeMethod("granted", arguments: nil)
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

extension AppDelegate: ASWebAuthenticationPresentationContextProviding {
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    if let win = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
      return win
    }
    return scenes.first?.windows.first ?? UIWindow()
  }
}
