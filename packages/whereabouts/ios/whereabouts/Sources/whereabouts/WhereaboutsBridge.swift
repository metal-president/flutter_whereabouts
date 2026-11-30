import CoreLocation
import Foundation

/// `Dart_PostCObject` (`NativeApi.postCObject` in Dart): posts a message to a
/// Dart port from any thread. A post to a closed port is dropped, so a result
/// for an isolate that is gone (after a hot restart) never reaches it.
public typealias DartPost = @convention(c) (Int64, UnsafeMutableRawPointer?) -> Int8

/// Where `WhereaboutsBridge` sends a result: a Dart port. Each message is a
/// list of 15 doubles: a result code, then the position.
///
/// Codes: 0 position, 1 no permission, 2 location services off, 3 no
/// position could be determined (timeout or no fix), 4 Info.plist has no
/// NSLocationWhenInUseUsageDescription, 5 other error (the latitude slot
/// holds the `CLError` code), 6 no position known (`lastKnown` only).
///
/// Position values, NaN when unknown: latitude, longitude, horizontal
/// accuracy, timestamp (milliseconds since 1970, UTC), ellipsoidal
/// altitude, its accuracy, altitude above mean sea level, its accuracy,
/// speed, speed accuracy, course, course accuracy, flags (1 source
/// information known, 2 simulated, 4 from an accessory), floor.
struct WhereaboutsCallback {
  let port: Int64
  let post: DartPost

  /// Posts the code and the values as a `Float64List`.
  func callAsFunction(
    _ code: Int, _ v0: Double, _ v1: Double, _ v2: Double, _ v3: Double, _ v4: Double,
    _ v5: Double, _ v6: Double, _ v7: Double, _ v8: Double, _ v9: Double, _ v10: Double,
    _ v11: Double, _ v12: Double, _ v13: Double
  ) {
    var values = [
      Double(code), v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13,
    ]
    values.withUnsafeMutableBytes { data in
      // A Dart_CObject of type Dart_CObject_kTypedData (7) holding
      // Dart_TypedData_kFloat64 (11) values; Dart copies it before
      // Dart_PostCObject returns.
      withUnsafeTemporaryAllocation(byteCount: 32, alignment: 8) { object in
        let base = object.baseAddress!
        base.initializeMemory(as: UInt8.self, repeating: 0, count: 32)
        base.storeBytes(of: Int32(7), as: Int32.self)
        base.storeBytes(of: Int32(11), toByteOffset: 8, as: Int32.self)
        base.storeBytes(of: data.count / MemoryLayout<Double>.size, toByteOffset: 16, as: Int.self)
        base.storeBytes(of: data.baseAddress, toByteOffset: 24, as: UnsafeMutableRawPointer?.self)
        _ = post(port, base)
      }
    }
  }
}

/// Location services, called from Dart through FFIgen bindings.
///
/// Every call ends with exactly one result, posted to the port it names
/// (`port`, posted with `post`) from any thread. Only the
/// "when in use" authorization is used; the "always" APIs are never
/// referenced.
@objc(WhereaboutsBridge)
public final class WhereaboutsBridge: NSObject {
  /// Determines a fresh position with `requestLocation()`.
  ///
  /// - Parameters:
  ///   - accuracy: 0 lowest, 1 low, 2 balanced, 3 high, 4 best.
  ///   - timeoutMillis: when to give up with code 3.
  ///   - engine: the engine of the calling isolate
  ///     (`PlatformDispatcher.engineId`), or -1.
  @objc public static func current(
    _ accuracy: Int, timeoutMillis: Int, engine: Int, port: Int64, post: DartPost
  ) {
    let done = WhereaboutsCallback(port: port, post: post)
    LocationThread.shared.run {
      LocationService.shared.current(
        accuracy: accuracy, timeoutMillis: timeoutMillis, engine: engine, done: done)
    }
  }

  /// The last position Core Location knows (`CLLocationManager.location`).
  @objc public static func lastKnown(_ port: Int64, post: DartPost) {
    let done = WhereaboutsCallback(port: port, post: post)
    LocationThread.shared.run { LocationService.shared.lastKnown(done: done) }
  }

  /// Drops the pending requests of [engine] without sending their results:
  /// the isolate that would receive them is gone (the engine went away, or a hot
  /// restart replaced the isolate). Other engines' requests go on. Returns
  /// once nothing more is sent to that engine.
  @objc public static func detach(_ engine: Int) {
    LocationThread.shared.sync { LocationService.shared.cancel(engine: engine) }
  }
}

/// Result codes of `WhereaboutsCallback`.
enum ResultCode: Int {
  case position = 0
  case permissionMissing = 1
  case serviceDisabled = 2
  case noFix = 3
  case missingUsageDescription = 4
  case error = 5
  case none = 6
}

/// Whether [location] has valid coordinates. Core Location marks invalid
/// ones with a negative horizontal accuracy.
func isUsable(_ location: CLLocation) -> Bool {
  location.horizontalAccuracy >= 0 && CLLocationCoordinate2DIsValid(location.coordinate)
}

/// Encodes a location for `WhereaboutsCallback`.
func send(_ done: WhereaboutsCallback, _ location: CLLocation) {
  let nan = Double.nan
  let vertical = location.verticalAccuracy >= 0
  var flags = 0.0
  if let info = location.sourceInformation {
    flags = 1 + (info.isSimulatedBySoftware ? 2 : 0) + (info.isProducedByAccessory ? 4 : 0)
  }
  done(
    ResultCode.position.rawValue,
    location.coordinate.latitude,
    location.coordinate.longitude,
    location.horizontalAccuracy,
    (location.timestamp.timeIntervalSince1970 * 1000).rounded(),
    vertical ? location.ellipsoidalAltitude : nan,
    vertical ? location.verticalAccuracy : nan,
    vertical ? location.altitude : nan,
    vertical ? location.verticalAccuracy : nan,
    location.speed >= 0 ? location.speed : nan,
    location.speedAccuracy >= 0 ? location.speedAccuracy : nan,
    location.course >= 0 ? location.course : nan,
    location.courseAccuracy >= 0 ? location.courseAccuracy : nan,
    flags,
    location.floor.map { Double($0.level) } ?? nan
  )
}

/// Sends a code without a position.
func send(_ done: WhereaboutsCallback, _ code: ResultCode, detail: Double = .nan) {
  let n = Double.nan
  done(code.rawValue, detail, n, n, n, n, n, n, n, n, n, n, n, n, n)
}

/// Whether the app may use location. Written without naming the "always"
/// authorization, which the plugin never references.
func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
  switch status {
  case .notDetermined, .denied, .restricted: return false
  default: return true
  }
}

/// The `desiredAccuracy` for an accuracy code of `WhereaboutsBridge`.
func desiredAccuracy(_ code: Int) -> CLLocationAccuracy {
  switch code {
  case 0: return kCLLocationAccuracyThreeKilometers
  case 1: return kCLLocationAccuracyKilometer
  case 2: return kCLLocationAccuracyHundredMeters
  case 3: return kCLLocationAccuracyNearestTenMeters
  default: return kCLLocationAccuracyBest
  }
}

/// A thread with a run loop that owns every `CLLocationManager` of the
/// plugin, so Core Location delivers their delegate calls there instead of
/// on the main thread.
final class LocationThread: Thread {
  static let shared: LocationThread = {
    let thread = LocationThread()
    thread.name = "whereabouts.location"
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

/// The state shared by the requests. Used on `LocationThread` only.
final class LocationService: NSObject, CLLocationManagerDelegate {
  static let shared = LocationService()

  private var stateManager: CLLocationManager?
  private var authorization = CLAuthorizationStatus.notDetermined
  private var servicesEnabled = true
  private var requests: [OneShotRequest] = []

  /// Creates the state manager on first use; its delegate keeps the
  /// authorization and the service state up to date.
  private func ensureState() -> CLLocationManager {
    if let stateManager { return stateManager }
    let manager = CLLocationManager()
    stateManager = manager
    // Read once now; the delegate keeps them current afterwards. This runs
    // on LocationThread, never on the main thread.
    refresh(manager)
    manager.delegate = self
    return manager
  }

  private func refresh(_ manager: CLLocationManager) {
    authorization = manager.authorizationStatus
    servicesEnabled = CLLocationManager.locationServicesEnabled()
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    // Called on creation and whenever the authorization or the location
    // services setting changes.
    refresh(manager)
  }

  private var authorized: Bool { isAuthorized(authorization) }

  /// The code that stops a request before it starts, if any.
  private func precondition() -> ResultCode? {
    guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil
    else { return .missingUsageDescription }
    // Read afresh on every call (on LocationThread, never the main thread):
    // right after the user grants permission, the delegate may not have
    // reported the change yet.
    refresh(ensureState())
    if !servicesEnabled { return .serviceDisabled }
    if !authorized { return .permissionMissing }
    return nil
  }

  func current(accuracy: Int, timeoutMillis: Int, engine: Int, done: WhereaboutsCallback) {
    if let code = precondition() {
      send(done, code)
      return
    }
    let request = OneShotRequest(engine: engine, done: done) { [weak self] finished in
      self?.requests.removeAll { $0 === finished }
    }
    requests.append(request)
    request.start(accuracy: desiredAccuracy(accuracy), timeoutMillis: timeoutMillis)
  }

  func lastKnown(done: WhereaboutsCallback) {
    if let code = precondition(), code != .serviceDisabled {
      send(done, code)
      return
    }
    if let location = ensureState().location, isUsable(location) {
      send(done, location)
    } else {
      send(done, .none)
    }
  }

  /// Drops the requests of [engine]; -1 (unknown) requests are kept.
  func cancel(engine: Int) {
    let dropped = requests.filter { $0.engine == engine }
    requests.removeAll { $0.engine == engine }
    for request in dropped { request.cancel() }
  }
}

/// One `current()` call: its own manager, `requestLocation()` and a timer.
/// Used on `LocationThread` only.
final class OneShotRequest: NSObject, CLLocationManagerDelegate {
  /// The engine of the calling isolate, or -1.
  let engine: Int
  private let manager = CLLocationManager()
  private var done: WhereaboutsCallback?
  private var timer: Timer?
  private let onFinish: (OneShotRequest) -> Void

  init(engine: Int, done: WhereaboutsCallback, onFinish: @escaping (OneShotRequest) -> Void) {
    self.engine = engine
    self.done = done
    self.onFinish = onFinish
  }

  func start(accuracy: CLLocationAccuracy, timeoutMillis: Int) {
    manager.desiredAccuracy = accuracy
    manager.delegate = self
    // The timeout runs here, independent of any Dart timer.
    let timer = Timer(timeInterval: Double(max(timeoutMillis, 0)) / 1000, repeats: false) {
      [weak self] _ in self?.finish { send($0, .noFix) }
    }
    RunLoop.current.add(timer, forMode: .default)
    self.timer = timer
    manager.requestLocation()
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    // A location with invalid coordinates is skipped; the timer still ends
    // the request if no valid one comes.
    guard let location = locations.last(where: isUsable) else { return }
    finish { send($0, location) }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    let code = (error as? CLError)?.code
    switch code {
    case .denied?: finish { send($0, .permissionMissing) }
    // requestLocation() reports once that it could not determine a position.
    case .locationUnknown?: finish { send($0, .noFix) }
    default:
      let detail = Double((error as NSError).code)
      finish { send($0, .error, detail: detail) }
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    // The user turned the permission off while the request was running.
    if !isAuthorized(manager.authorizationStatus) {
      finish { send($0, .permissionMissing) }
    }
  }

  /// Ends the request without a callback.
  func cancel() {
    done = nil
    stop()
  }

  private func finish(_ deliver: (WhereaboutsCallback) -> Void) {
    guard let done else { return }
    self.done = nil
    stop()
    deliver(done)
    onFinish(self)
  }

  private func stop() {
    timer?.invalidate()
    timer = nil
    manager.delegate = nil
    manager.stopUpdatingLocation()
  }
}
