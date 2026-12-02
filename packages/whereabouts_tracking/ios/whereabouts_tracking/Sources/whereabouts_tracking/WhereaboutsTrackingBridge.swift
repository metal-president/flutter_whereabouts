import CoreLocation
import Foundation
import UIKit

/// `Dart_PostCObject` (`NativeApi.postCObject` in Dart): posts a message to a
/// Dart port from any thread. A post to a closed port is dropped, so a code
/// for an isolate that is gone (after a hot restart) never reaches it.
public typealias DartPost = @convention(c) (Int64, UnsafeMutableRawPointer?) -> Int8

/// Bytes allocated for a `Dart_CObject`: more than the struct takes on a
/// 64-bit platform.
let dartCObjectSize = 64

/// Codes posted for a session: the first one answers `start`.
enum SessionCode: Int64 {
  case started = 0
  case permissionMissing = 1
  case missingUsageDescription = 2
  case backgroundModeMissing = 3
  case notInForeground = 4
}

/// Where a session posts its codes: a Dart port. Each message is an integer.
struct SessionPort {
  let port: Int64
  let post: DartPost

  /// Posts [code] as an `int`.
  func send(_ code: SessionCode) {
    // A Dart_CObject of type Dart_CObject_kInt64 (3). The header of the Dart
    // SDK is not visible here, so the struct is laid out by hand for the
    // 64-bit ABI: type (int32) at 0, then the value union at 8, whose
    // as_int64 is the value. All of it is allocated and zeroed.
    withUnsafeTemporaryAllocation(byteCount: dartCObjectSize, alignment: 8) { object in
      let base = object.baseAddress!
      base.initializeMemory(as: UInt8.self, repeating: 0, count: dartCObjectSize)
      base.storeBytes(of: Int32(3), as: Int32.self)
      base.storeBytes(of: code.rawValue, toByteOffset: 8, as: Int64.self)
      _ = post(port, base)
    }
  }
}

/// Background tracking, called from Dart through FFIgen bindings.
///
/// A session keeps the app running while it is in the background: a
/// location manager with `allowsBackgroundLocationUpdates` that asks for
/// little (the positions come from the watch of package:whereabouts, whose
/// managers keep receiving them while the app runs), and, from iOS 17, a
/// `CLBackgroundActivitySession`, and from iOS 18 a `CLServiceSession`. Only
/// the "when in use" authorization is used; the "always" APIs are never
/// referenced, and nothing asks for permission.
@objc(WhereaboutsTrackingBridge)
public final class WhereaboutsTrackingBridge: NSObject {
  /// Starts session [id] of [engine]. The answer is posted to `port`: 0
  /// started, 1 no permission, 2 Info.plist has no
  /// NSLocationWhenInUseUsageDescription, 3 Info.plist has no `location`
  /// background mode, 4 the app is in the background. Each isolate numbers
  /// its own sessions, so a session is known by its engine and its id
  /// together.
  ///
  /// - Parameters:
  ///   - engine: the engine of the calling isolate
  ///     (`PlatformDispatcher.engineId`), or -1.
  ///   - activityType: 0 other, 1 automotive navigation, 2 fitness,
  ///     3 other navigation, 4 airborne; the same as the watch, so that iOS
  ///     pauses both alike.
  ///   - pausesAutomatically: the same as the watch.
  ///   - showsIndicator: `showsBackgroundLocationIndicator`.
  @objc public static func start(
    _ id: Int, engine: Int, activityType: Int, pausesAutomatically: Bool,
    showsIndicator: Bool, port: Int64, post: DartPost
  ) {
    let key = SessionKey(engine: engine, id: id)
    let config = KeeperConfig(
      activityType: activityType, pausesAutomatically: pausesAutomatically,
      showsIndicator: showsIndicator)
    let target = SessionPort(port: port, post: post)
    // iOS keeps an app running for location updates started in the
    // foreground only. The state can be read on the main thread only, where
    // the Dart isolate of an app usually runs; elsewhere it is not checked.
    if Thread.isMainThread && UIApplication.shared.applicationState == .background {
      target.send(.notInForeground)
      return
    }
    TrackingThread.shared.run {
      Sessions.shared.start(key: key, config: config, port: target)
    }
  }

  /// Applies the pause settings of the watch to session [id] of [engine].
  @objc public static func update(
    _ id: Int, engine: Int, activityType: Int, pausesAutomatically: Bool
  ) {
    let key = SessionKey(engine: engine, id: id)
    TrackingThread.shared.run {
      Sessions.shared.update(
        key: key, activityType: activityType, pausesAutomatically: pausesAutomatically)
    }
  }

  /// Ends session [id] of [engine]. When this returns, nothing more is posted
  /// for it, so the caller may close its port. Ending waits at most 100 ms
  /// for the tracking thread and otherwise finishes there.
  @objc public static func stop(_ id: Int, engine: Int) {
    let key = SessionKey(engine: engine, id: id)
    TrackingThread.shared.sync(timeout: 0.1) { Sessions.shared.stop(key: key) }
  }

  /// Ends the sessions of [engine]: the isolate that started them is gone
  /// (the engine went away, or a hot restart replaced the isolate). Other
  /// engines' sessions go on.
  @objc public static func detach(_ engine: Int) {
    TrackingThread.shared.sync { Sessions.shared.detach(engine: engine) }
  }
}

/// A session: the engine of the isolate that started it (-1 when unknown)
/// and the id that isolate gave it.
struct SessionKey: Hashable {
  let engine: Int
  let id: Int
}

/// The settings of a keeper.
struct KeeperConfig {
  var activityType: Int
  var pausesAutomatically: Bool
  let showsIndicator: Bool
}

/// Whether `Info.plist` lists the `location` background mode. Setting
/// `allowsBackgroundLocationUpdates` without it raises an exception.
func hasLocationBackgroundMode() -> Bool {
  let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
  return modes?.contains("location") ?? false
}

/// Whether the app may use location. Written without naming the "always"
/// authorization.
func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
  switch status {
  case .notDetermined, .denied, .restricted: return false
  default: return true
  }
}

/// The `CLActivityType` for an activity code.
func clActivityType(_ code: Int) -> CLActivityType {
  switch code {
  case 1: return .automotiveNavigation
  case 2: return .fitness
  case 3: return .otherNavigation
  case 4: return .airborne
  default: return .other
  }
}

/// The running sessions. Used on `TrackingThread` only.
final class Sessions {
  static let shared = Sessions()

  private var keepers: [SessionKey: Keeper] = [:]

  func start(key: SessionKey, config: KeeperConfig, port: SessionPort) {
    // A session with the same key that is still running (an isolate without
    // an engine id reusing an id) is replaced.
    keepers.removeValue(forKey: key)?.stop()
    guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil
    else {
      port.send(.missingUsageDescription)
      return
    }
    guard hasLocationBackgroundMode() else {
      port.send(.backgroundModeMissing)
      return
    }
    let keeper = Keeper(config: config)
    // Location services off is not an error: the watch waits for them.
    if CLLocationManager.locationServicesEnabled() && !isAuthorized(keeper.authorization) {
      port.send(.permissionMissing)
      return
    }
    keepers[key] = keeper
    keeper.start()
    port.send(.started)
  }

  func update(key: SessionKey, activityType: Int, pausesAutomatically: Bool) {
    keepers[key]?.update(activityType: activityType, pausesAutomatically: pausesAutomatically)
  }

  func stop(key: SessionKey) {
    keepers.removeValue(forKey: key)?.stop()
  }

  func detach(engine: Int) {
    for (key, keeper) in keepers where key.engine == engine {
      keepers.removeValue(forKey: key)
      keeper.stop()
    }
  }
}

/// Keeps the app running in the background for one session. Used on
/// `TrackingThread` only.
final class Keeper: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var config: KeeperConfig
  /// `CLBackgroundActivitySession` (iOS 17+) and `CLServiceSession`
  /// (iOS 18+), typed `AnyObject` so that the class builds for iOS 15.
  private var activitySession: AnyObject?
  private var serviceSession: AnyObject?

  init(config: KeeperConfig) {
    self.config = config
  }

  var authorization: CLAuthorizationStatus { manager.authorizationStatus }

  func start() {
    // Asks for as little as possible: the watch of package:whereabouts sets
    // the accuracy. iOS keeps the app running while this manager updates,
    // and the watch's managers keep receiving positions meanwhile.
    manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    manager.distanceFilter = CLLocationDistanceMax
    configure()
    manager.allowsBackgroundLocationUpdates = true
    manager.showsBackgroundLocationIndicator = config.showsIndicator
    manager.delegate = self
    manager.startUpdatingLocation()
    if #available(iOS 17.0, *) {
      activitySession = CLBackgroundActivitySession()
    }
    startServiceSession()
  }

  /// Creates the service session once the app has permission: without it, a
  /// service session can show the permission prompt. Location services off
  /// also read as no permission; the session then comes once they are back
  /// on (`locationManagerDidChangeAuthorization`).
  private func startServiceSession() {
    guard serviceSession == nil, isAuthorized(manager.authorizationStatus) else { return }
    if #available(iOS 18.0, *) {
      serviceSession = CLServiceSession(authorization: .whenInUse)
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    startServiceSession()
  }

  func update(activityType: Int, pausesAutomatically: Bool) {
    config.activityType = activityType
    config.pausesAutomatically = pausesAutomatically
    configure()
  }

  func stop() {
    manager.delegate = nil
    manager.stopUpdatingLocation()
    manager.allowsBackgroundLocationUpdates = false
    if #available(iOS 17.0, *) {
      (activitySession as? CLBackgroundActivitySession)?.invalidate()
    }
    activitySession = nil
    if #available(iOS 18.0, *) {
      (serviceSession as? CLServiceSession)?.invalidate()
    }
    serviceSession = nil
  }

  private func configure() {
    manager.activityType = clActivityType(config.activityType)
    manager.pausesLocationUpdatesAutomatically = config.pausesAutomatically
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    // The positions come from the watch.
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    // The watch reports errors.
  }
}

/// A thread with a run loop that owns the location managers of the plugin,
/// so Core Location delivers their delegate calls there instead of on the
/// main thread.
final class TrackingThread: Thread {
  static let shared: TrackingThread = {
    let thread = TrackingThread()
    thread.name = "whereabouts_tracking"
    thread.qualityOfService = .userInitiated
    thread.start()
    thread.ready.wait()
    return thread
  }()

  private let ready = DispatchSemaphore(value: 0)
  private var runLoop: CFRunLoop?

  override func main() {
    runLoop = CFRunLoopGetCurrent()
    // A port keeps the run loop running while nothing else is scheduled.
    RunLoop.current.add(NSMachPort(), forMode: .default)
    ready.signal()
    while true {
      autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) }
    }
  }

  /// Runs [block] on this thread.
  func run(_ block: @escaping () -> Void) {
    guard let runLoop else { return }
    CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
    CFRunLoopWakeUp(runLoop)
  }

  /// Runs [block] on this thread and waits for it, at most [timeout]
  /// seconds; after that it still runs, without being waited for.
  func sync(timeout: TimeInterval, _ block: @escaping () -> Void) {
    if Thread.current === self {
      block()
      return
    }
    let done = DispatchSemaphore(value: 0)
    run {
      block()
      done.signal()
    }
    _ = done.wait(timeout: .now() + timeout)
  }

  /// Runs [block] on this thread and waits for it. This thread never waits
  /// for another one, so this cannot deadlock.
  func sync(_ block: @escaping () -> Void) {
    if Thread.current === self {
      block()
      return
    }
    let done = DispatchSemaphore(value: 0)
    run {
      block()
      done.signal()
    }
    done.wait()
  }
}
