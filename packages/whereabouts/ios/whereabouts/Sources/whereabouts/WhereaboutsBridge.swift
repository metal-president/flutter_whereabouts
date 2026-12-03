import CoreLocation
import Foundation

/// `Dart_PostCObject` (`NativeApi.postCObject` in Dart): posts a message to a
/// Dart port from any thread. A post to a closed port is dropped, so a result
/// for an isolate that is gone (after a hot restart) never reaches it.
public typealias DartPost = @convention(c) (Int64, UnsafeMutableRawPointer?) -> Int8

/// Bytes allocated for a `Dart_CObject`: more than the struct takes on a
/// 64-bit platform.
let dartCObjectSize = 64

/// Where `WhereaboutsBridge` sends a result: a Dart port. Each message is a
/// list of 15 doubles: a result code, then the position.
///
/// Codes: 0 position, 1 no permission, 2 location services off, 3 no
/// position could be determined (timeout or no fix), 4 Info.plist has no
/// NSLocationWhenInUseUsageDescription, 5 other error (the latitude slot
/// holds the `CLError` code), 6 no position known (`lastKnown` only).
///
/// Watch events: 20 paused by iOS, 22 resumed, 23 signal lost (the latitude
/// slot holds the time of the last position, in milliseconds since 1970).
/// Codes 1, 4 and 5 end a watch. Location services turned off or on are
/// followed on the Dart side, which applies the settings again
/// (`updateWatch`) once they are back on.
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
      // Dart_PostCObject returns. The header of the Dart SDK is not visible
      // here, so the struct is laid out by hand for the 64-bit ABI: type
      // (int32) at 0, then the value union at 8, whose as_typed_data holds
      // type (int32) at 8, length (intptr_t, in elements) at 16 and values
      // (pointer) at 24. The whole struct is smaller than 64 bytes; all of
      // it is allocated and zeroed, so nothing past the fields used is left
      // undefined.
      withUnsafeTemporaryAllocation(byteCount: dartCObjectSize, alignment: 8) { object in
        let base = object.baseAddress!
        base.initializeMemory(as: UInt8.self, repeating: 0, count: dartCObjectSize)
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

  /// Drops the pending requests and watches of [engine] without sending
  /// their results: the isolate that would receive them is gone (the engine
  /// went away, or a hot restart replaced the isolate). Other engines'
  /// requests and watches go on. Returns once nothing more is sent to that
  /// engine.
  @objc public static func detach(_ engine: Int) {
    WatchCallbacks.clear(engine: engine)
    LocationThread.shared.sync { LocationService.shared.cancel(engine: engine) }
  }

  /// Starts position updates for watch [id] of [engine]: events are posted to
  /// `port` until `stopWatch(id, engine:)`, or until an event that ends the
  /// watch.
  /// Each isolate numbers its own watches, so a watch is known by its engine
  /// and its id together.
  ///
  /// - Parameters:
  ///   - accuracy: 0 lowest, 1 low, 2 balanced, 3 high, 4 best.
  ///   - distanceFilter: meters; 0 for every update.
  ///   - engine: the engine of the calling isolate
  ///     (`PlatformDispatcher.engineId`), or -1.
  ///   - activityType: 0 other, 1 automotive navigation, 2 fitness,
  ///     3 other navigation, 4 airborne.
  @objc public static func startWatch(
    _ id: Int, engine: Int, accuracy: Int, distanceFilter: Double, activityType: Int,
    pausesAutomatically: Bool, port: Int64, post: DartPost
  ) {
    let settings = WatchConfig(
      accuracy: accuracy, distanceFilter: distanceFilter, activityType: activityType,
      pausesAutomatically: pausesAutomatically)
    let key = WatchKey(engine: engine, id: id)
    let callback = WatchCallbacks.register(key, WhereaboutsCallback(port: port, post: post))
    LocationThread.shared.run {
      LocationService.shared.startWatch(key: key, settings: settings, callback: callback)
    }
  }

  /// Applies new settings to watch [id] of [engine] without stopping it.
  @objc public static func updateWatch(
    _ id: Int, engine: Int, accuracy: Int, distanceFilter: Double, activityType: Int,
    pausesAutomatically: Bool
  ) {
    let settings = WatchConfig(
      accuracy: accuracy, distanceFilter: distanceFilter, activityType: activityType,
      pausesAutomatically: pausesAutomatically)
    let key = WatchKey(engine: engine, id: id)
    LocationThread.shared.run { LocationService.shared.updateWatch(key: key, settings: settings) }
  }

  /// Stops watch [id] of [engine]. When this returns, nothing more is posted
  /// for it, so the caller may close its port. Posting stops right away;
  /// stopping the updates waits at most 100 ms for the location thread and
  /// otherwise finishes there.
  @objc public static func stopWatch(_ id: Int, engine: Int) {
    let key = WatchKey(engine: engine, id: id)
    WatchCallbacks.remove(key)
    LocationThread.shared.sync(timeout: 0.1) { LocationService.shared.stopWatch(key: key) }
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
  case paused = 20
  case resumed = 22
  case signalLost = 23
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

/// The state shared by the requests. Used on `LocationThread` only.
final class LocationService: NSObject, CLLocationManagerDelegate {
  static let shared = LocationService()

  private var stateManager: CLLocationManager?
  private var authorization = CLAuthorizationStatus.notDetermined
  private var servicesEnabled = true
  private var requests: [OneShotRequest] = []
  private var watches: [WatchKey: WatchSession] = [:]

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

  /// Drops the requests and watches of [engine]; those of an unknown engine
  /// (-1) are kept.
  func cancel(engine: Int) {
    let dropped = requests.filter { $0.engine == engine }
    requests.removeAll { $0.engine == engine }
    for request in dropped { request.cancel() }
    for (key, watch) in watches where key.engine == engine {
      watches.removeValue(forKey: key)
      watch.stop()
    }
  }

  func startWatch(key: WatchKey, settings: WatchConfig, callback: WatchCallback) {
    // A watch with the same key that is still running (an isolate without an
    // engine id reusing an id) is replaced.
    watches.removeValue(forKey: key)?.stop()
    // Stopped before it started.
    guard callback.isActive else { return }
    guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil
    else {
      callback.call { send($0, .missingUsageDescription) }
      WatchCallbacks.remove(key, ifSame: callback)
      return
    }
    _ = ensureState()
    // Location services off is not an error for a watch: it waits for them.
    if servicesEnabled && !authorized {
      callback.call { send($0, .permissionMissing) }
      WatchCallbacks.remove(key, ifSame: callback)
      return
    }
    let watch = WatchSession(callback: callback, settings: settings) { [weak self] ended in
      if self?.watches[key] === ended { self?.watches.removeValue(forKey: key) }
      WatchCallbacks.remove(key, ifSame: callback)
    }
    watches[key] = watch
    watch.start()
  }

  func updateWatch(key: WatchKey, settings: WatchConfig) {
    watches[key]?.apply(settings)
  }

  func stopWatch(key: WatchKey) {
    watches.removeValue(forKey: key)?.stop()
  }
}

/// The callback of a watch. It can be withdrawn from any thread: once
/// `clear()` returns, it is never called again, because calls happen under
/// the same lock.
final class WatchCallback {
  private let lock = NSLock()
  private var done: WhereaboutsCallback?

  init(_ done: WhereaboutsCallback) { self.done = done }

  var isActive: Bool {
    lock.lock()
    defer { lock.unlock() }
    return done != nil
  }

  /// Calls [deliver] with the callback unless it was withdrawn; whether it
  /// was called.
  @discardableResult
  func call(_ deliver: (WhereaboutsCallback) -> Void) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard let done else { return false }
    deliver(done)
    return true
  }

  func clear() {
    lock.lock()
    done = nil
    lock.unlock()
  }
}

/// A watch: the engine of the isolate that started it (-1 when unknown) and
/// the id that isolate gave it.
struct WatchKey: Hashable {
  let engine: Int
  let id: Int
}

/// The callbacks of the running watches, by key. Used from any thread.
enum WatchCallbacks {
  private static let lock = NSLock()
  private static var callbacks: [WatchKey: WatchCallback] = [:]

  /// Registers the callback of watch [key], withdrawing the one it replaces.
  static func register(_ key: WatchKey, _ done: WhereaboutsCallback) -> WatchCallback {
    let callback = WatchCallback(done)
    lock.lock()
    let replaced = callbacks.updateValue(callback, forKey: key)
    lock.unlock()
    replaced?.clear()
    return callback
  }

  /// Withdraws the callback of watch [key].
  static func remove(_ key: WatchKey) {
    lock.lock()
    let callback = callbacks.removeValue(forKey: key)
    lock.unlock()
    callback?.clear()
  }

  /// Withdraws [callback], and removes it if it is still the one of [key].
  static func remove(_ key: WatchKey, ifSame callback: WatchCallback) {
    lock.lock()
    if callbacks[key] === callback { callbacks.removeValue(forKey: key) }
    lock.unlock()
    callback.clear()
  }

  /// Withdraws the callbacks of every watch of [engine].
  static func clear(engine: Int) {
    lock.lock()
    let keys = callbacks.keys.filter { $0.engine == engine }
    let dropped = keys.compactMap { callbacks.removeValue(forKey: $0) }
    lock.unlock()
    for callback in dropped { callback.clear() }
  }
}

/// The settings of a watch, from `WhereaboutsBridge.startWatch`.
struct WatchConfig {
  let accuracy: Int
  let distanceFilter: Double
  let activityType: Int
  let pausesAutomatically: Bool
}

/// One `watch()`: its own manager and `startUpdatingLocation()`. Used on
/// `LocationThread` only.
final class WatchSession: NSObject, CLLocationManagerDelegate {
  /// With no distance filter, positions keep coming; this long without one
  /// means the signal is lost.
  static let signalLostAfter: TimeInterval = 30

  private let manager = CLLocationManager()
  private let callback: WatchCallback
  private let onEnd: (WatchSession) -> Void
  private var settings: WatchConfig
  private var updating = false
  private var signalLost = false
  /// When the last position arrived (or updates started): the lost signal
  /// is measured from it, since a cached position can carry an old time.
  private var lastReceived = Date()
  /// The time of the last position (or when the watch started), which a
  /// lost signal reports. Kept when the updates start again.
  private var lastPosition = Date()
  private var timer: Timer?
  /// Checks the permission again shortly before ending the watch.
  private var permissionCheck: Timer?

  init(
    callback: WatchCallback, settings: WatchConfig,
    onEnd: @escaping (WatchSession) -> Void
  ) {
    self.callback = callback
    self.settings = settings
    self.onEnd = onEnd
  }

  func start() {
    configure()
    manager.delegate = self
    // Started also while location services are off.
    begin()
  }

  /// Applies [settings] and starts the updates again, which also brings
  /// them back after location services were off.
  func apply(_ settings: WatchConfig) {
    self.settings = settings
    configure()
    manager.stopUpdatingLocation()
    begin()
  }

  /// Ends the watch without a callback.
  func stop() {
    callback.clear()
    timer?.invalidate()
    timer = nil
    permissionCheck?.invalidate()
    permissionCheck = nil
    manager.delegate = nil
    manager.stopUpdatingLocation()
  }

  private func configure() {
    manager.desiredAccuracy = desiredAccuracy(settings.accuracy)
    manager.distanceFilter =
      settings.distanceFilter > 0 ? settings.distanceFilter : kCLDistanceFilterNone
    manager.activityType = activityType(settings.activityType)
    manager.pausesLocationUpdatesAutomatically = settings.pausesAutomatically
  }

  private func begin() {
    updating = true
    lastReceived = Date()
    manager.startUpdatingLocation()
    restartTimer()
  }

  private func restartTimer() {
    timer?.invalidate()
    timer = nil
    guard updating, settings.distanceFilter <= 0 else { return }
    let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.checkSignal() }
    RunLoop.current.add(timer, forMode: .default)
    self.timer = timer
  }

  private func checkSignal() {
    if !signalLost && Date().timeIntervalSince(lastReceived) >= Self.signalLostAfter {
      loseSignal()
    }
  }

  private func loseSignal() {
    signalLost = true
    emit(.signalLost, detail: (lastPosition.timeIntervalSince1970 * 1000).rounded())
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    // Locations with invalid coordinates are skipped.
    for location in locations where isUsable(location) {
      lastReceived = Date()
      lastPosition = location.timestamp
      signalLost = false
      guard callback.call({ send($0, location) }) else { return }
    }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    switch (error as? CLError)?.code {
    // A position cannot be determined right now; updates go on.
    case .locationUnknown?:
      if !signalLost { loseSignal() }
    case .denied?:
      // Denied also comes when location services are turned off.
      checkPermission()
    default:
      end(.error, detail: Double((error as NSError).code))
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    checkPermission()
  }

  /// Ends the watch if the permission is missing. Location services off also
  /// reads as "not authorized"; that case is followed on the Dart side and
  /// does not end the watch. Right after location services are turned back
  /// on (or when the app returns to the foreground), a change or an error
  /// from while they were off can still arrive, and the authorization may
  /// not read as granted yet, so the answer is confirmed a second later.
  private func checkPermission() {
    guard permissionCheck == nil, permissionMissing else { return }
    let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
      guard let self else { return }
      self.permissionCheck = nil
      if self.permissionMissing { self.end(.permissionMissing) }
    }
    RunLoop.current.add(timer, forMode: .default)
    permissionCheck = timer
  }

  private var permissionMissing: Bool {
    CLLocationManager.locationServicesEnabled() && !isAuthorized(manager.authorizationStatus)
  }

  func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
    timer?.invalidate()
    timer = nil
    emit(.paused)
  }

  func locationManagerDidResumeLocationUpdates(_ manager: CLLocationManager) {
    lastReceived = Date()
    restartTimer()
    emit(.resumed)
  }

  private func emit(_ code: ResultCode, detail: Double = .nan) {
    callback.call { send($0, code, detail: detail) }
  }

  /// Sends an event that ends the watch, then stops.
  private func end(_ code: ResultCode, detail: Double = .nan) {
    guard callback.call({ send($0, code, detail: detail) }) else { return }
    stop()
    onEnd(self)
  }
}

/// The `CLActivityType` for an activity code of `WhereaboutsBridge`.
func activityType(_ code: Int) -> CLActivityType {
  switch code {
  case 1: return .automotiveNavigation
  case 2: return .fitness
  case 3: return .otherNavigation
  case 4: return .airborne
  default: return .other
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
