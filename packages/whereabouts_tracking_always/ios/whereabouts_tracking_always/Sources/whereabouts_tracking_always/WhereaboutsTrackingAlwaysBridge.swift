import CoreLocation
import Foundation
import UIKit

/// `Dart_PostCObject` (`NativeApi.postCObject` in Dart): posts a message to a
/// Dart port from any thread. A post to a closed port is dropped, so a
/// message for an isolate that is gone (after a hot restart) never reaches
/// it.
public typealias DartPost = @convention(c) (Int64, UnsafeMutableRawPointer?) -> Int8

/// Bytes allocated for a `Dart_CObject`: more than the struct takes on a
/// 64-bit platform.
let dartCObjectSize = 64

/// Codes posted for a session: the first one answers `start`, a later one
/// ends the session.
enum SessionCode: Int64 {
  case started = 0
  case permissionMissing = 1
  case missingUsageDescription = 2
  case backgroundModeMissing = 3
  case notInForeground = 4
  case backgroundPermissionMissing = 7
  case handlerMissing = 8
  case stopped = 12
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

/// Where events of the tracking after the app has ended go: a Dart port.
/// Each message is the UTF-8 bytes of a JSON object: an event, or one of the
/// type `stopped` after `stopAll`.
struct EventPort {
  let port: Int64
  let post: DartPost

  /// Posts [text] as a `Uint8List`.
  func send(_ text: String) {
    var bytes = Array(text.utf8)
    bytes.withUnsafeMutableBytes { buffer in
      // A Dart_CObject of type Dart_CObject_kTypedData (7) holding
      // Dart_TypedData_kUint8 (2) values; Dart copies it before
      // Dart_PostCObject returns. Laid out by hand for the 64-bit ABI: type
      // (int32) at 0, then as_typed_data at 8: type (int32) at 8, length
      // (intptr_t) at 16, values (pointer) at 24.
      withUnsafeTemporaryAllocation(byteCount: dartCObjectSize, alignment: 8) { object in
        let base = object.baseAddress!
        base.initializeMemory(as: UInt8.self, repeating: 0, count: dartCObjectSize)
        base.storeBytes(of: Int32(7), as: Int32.self)
        base.storeBytes(of: Int32(2), toByteOffset: 8, as: Int32.self)
        base.storeBytes(of: buffer.count, toByteOffset: 16, as: Int.self)
        base.storeBytes(of: buffer.baseAddress, toByteOffset: 24, as: UnsafeMutableRawPointer?.self)
        _ = post(port, base)
      }
    }
  }
}

/// Background location updates, called from Dart through FFIgen bindings.
///
/// A session keeps the app running while it is in the background: a
/// location manager with `allowsBackgroundLocationUpdates` that asks for
/// little (the positions come from the watch of package:whereabouts, whose
/// managers keep receiving them while the app runs), and, from iOS 17, a
/// `CLBackgroundActivitySession`, and from iOS 18 a `CLServiceSession`.
///
/// The session also monitors significant location changes and a region
/// around the device, so that iOS starts the app again after it has ended,
/// and its settings are stored. Once no isolate runs the session any more, a `Tracker` takes over
/// the updates and sends the positions to a Dart receiver (`Delivery`).
/// Nothing asks for permission.
@objc(WhereaboutsTrackingAlwaysBridge)
public final class WhereaboutsTrackingAlwaysBridge: NSObject {
  /// Starts session [id] of [engine]. The answer is posted to `port`: 0
  /// started, 1 no permission, 2 Info.plist has no
  /// NSLocationWhenInUseUsageDescription, 3 Info.plist has no `location`
  /// background mode, 4 the app is in the background, 7 no "always"
  /// permission, 8 no handler. Later, 12: ended by
  /// `stopAll`. Each isolate numbers its own sessions, so a session is known
  /// by its engine and its id together.
  ///
  /// - Parameters:
  ///   - engine: the engine of the calling isolate
  ///     (`PlatformDispatcher.engineId`), or -1.
  ///   - accuracy: 0 lowest, 1 low, 2 balanced, 3 high, 4 best: stored for
  ///     the tracking after the app has ended.
  ///   - distanceFilter: meters, 0 for every update: stored likewise.
  ///   - activityType: 0 other, 1 automotive navigation, 2 fitness,
  ///     3 other navigation, 4 airborne; the same as the watch, so that iOS
  ///     pauses both alike.
  ///   - pausesAutomatically: the same as the watch.
  ///   - showsIndicator: `showsBackgroundLocationIndicator`.
  ///   - persistPending: whether the positions waiting for the
  ///     handler after the app has ended are kept on the device.
  ///   - maxAccuracy: the position filter, applied in Dart to the positions
  ///     of the tracking after the app has ended: meters, 0 for no limit.
  ///   - maxAge: microseconds, 0 for no limit.
  ///   - maxSpeed: meters per second, 0 for no limit.
  @objc public static func start(
    _ id: Int, engine: Int, accuracy: Int, distanceFilter: Double, activityType: Int,
    pausesAutomatically: Bool, showsIndicator: Bool, persistPending: Bool,
    maxAccuracy: Double, maxAge: Int, maxSpeed: Double,
    port: Int64, post: DartPost
  ) {
    let key = SessionKey(engine: engine, id: id)
    var config = TrackingConfig(
      accuracy: accuracy, distanceFilter: distanceFilter, activityType: activityType,
      pausesAutomatically: pausesAutomatically, showsIndicator: showsIndicator,
      persistPending: persistPending)
    config.setFilter(maxAccuracy: maxAccuracy, maxAge: maxAge, maxSpeed: maxSpeed)
    let target = SessionPort(port: port, post: post)
    // iOS keeps an app running for location updates started in the
    // foreground only. The state can be read on the main thread only, where
    // the Dart isolate of an app usually runs; elsewhere it is not checked.
    if Thread.isMainThread && UIApplication.shared.applicationState == .background {
      target.send(.notInForeground)
      return
    }
    BackgroundThread.shared.run {
      Store.shared.readAgain()
      Sessions.shared.start(key: key, config: config, port: target)
    }
  }

  /// Applies the settings of the watch, with its position filter (as in
  /// `start`), to session [id] of [engine].
  @objc public static func update(
    _ id: Int, engine: Int, accuracy: Int, distanceFilter: Double, activityType: Int,
    pausesAutomatically: Bool, maxAccuracy: Double, maxAge: Int, maxSpeed: Double
  ) {
    let key = SessionKey(engine: engine, id: id)
    BackgroundThread.shared.run {
      Sessions.shared.update(
        key: key, accuracy: accuracy, distanceFilter: distanceFilter,
        activityType: activityType, pausesAutomatically: pausesAutomatically,
        maxAccuracy: maxAccuracy, maxAge: maxAge, maxSpeed: maxSpeed)
    }
  }

  /// Ends session [id] of [engine], and with it the tracking after the app
  /// has ended. When this returns, nothing more is posted for it, so the
  /// caller may close its port. Ending waits at most 100 ms for the
  /// background thread and otherwise finishes there.
  @objc public static func stop(_ id: Int, engine: Int) {
    let key = SessionKey(engine: engine, id: id)
    BackgroundThread.shared.sync(timeout: 0.1) { Sessions.shared.stop(key: key) }
  }

  /// Ends the sessions and receivers of [engine]: the isolate that started
  /// them is gone (the engine went away, or a hot restart replaced the
  /// isolate). The tracking goes on after the app has ended. Other engines'
  /// sessions go on.
  @objc public static func detach(_ engine: Int) {
    BackgroundThread.shared.sync { Sessions.shared.detach(engine: engine) }
  }

  /// Ends every session (code 12) and the tracking after the app has ended.
  @objc public static func stopAll() {
    BackgroundThread.shared.sync {
      Store.shared.readAgain(resume: false)
      Sessions.shared.stopAll()
    }
  }

  /// Why and when the tracking last ended, as JSON
  /// (`{"reason": "stopped" | "permissionMissing" | "failed", "time": ms}`),
  /// or nil.
  @objc public static func lastEnd() -> String? {
    var json: String?
    BackgroundThread.shared.sync {
      Store.shared.readAgain()
      json = Store.shared.lastEndJSON
    }
    return json
  }

  /// Whether a session or the tracking after the app has ended runs.
  @objc public static func isRunning() -> Bool {
    var running = false
    BackgroundThread.shared.sync {
      Store.shared.readAgain()
      running = Sessions.shared.isRunning
    }
    return running
  }

  /// Stores the callback handles of the Dart dispatcher and handler (0 and 0
  /// to clear them).
  @objc public static func storeHandles(_ dispatcher: Int64, handler: Int64) {
    BackgroundThread.shared.sync {
      Store.shared.readAgain()
      Store.shared.setHandles(dispatcher: dispatcher, handler: handler)
    }
  }

  /// The stored handler's callback handle, or 0.
  @objc public static func handlerHandle() -> Int64 {
    var handle: Int64 = 0
    BackgroundThread.shared.sync {
      Store.shared.readAgain()
      handle = Store.shared.handler
    }
    return handle
  }

  /// Sends the events of the tracking after the app has ended to `port`, as
  /// the UTF-8 bytes of JSON objects, until `stopReceiving(receiver)`.
  @objc public static func startReceiving(
    _ receiver: Int, engine: Int, headless: Bool, port: Int64, post: DartPost
  ) {
    let target = EventPort(port: port, post: post)
    BackgroundThread.shared.run {
      Delivery.shared.addReceiver(receiver, engine: engine, headless: headless, port: target)
    }
  }

  /// Stops sending events to [receiver]. When this returns, nothing more is
  /// posted to it; the events it has not acknowledged go to another one.
  @objc public static func stopReceiving(_ receiver: Int) {
    BackgroundThread.shared.sync { Delivery.shared.removeReceiver(receiver) }
  }

  /// Marks the event [seq] as handled.
  @objc public static func acknowledge(_ seq: Int64) {
    BackgroundThread.shared.run { Delivery.shared.acknowledge(seq) }
  }

  /// Records that the handler has failed [attempts] times for the event
  /// [seq], which it gets again.
  @objc public static func failed(_ seq: Int64, attempts: Int) {
    BackgroundThread.shared.run { Delivery.shared.failed(seq, attempts: attempts) }
  }

  /// Ends the background isolate, [receiver], which did not find the stored
  /// handler [handler]; its unacknowledged events wait. When this returns,
  /// nothing more is posted to it.
  @objc public static func handlerMissing(_ receiver: Int, handler: Int64) {
    BackgroundThread.shared.sync { Delivery.shared.handlerMissing(receiver, handler: handler) }
  }

  /// Starts and stops the headless engine for the handler; set by the plugin.
  /// Called on the main thread.
  static var startBackground: ((Int64) -> Bool)?
  static var stopBackground: (() -> Void)?

  /// Called once the app has finished launching, also in the background
  /// when iOS starts it for a significant location change: resumes the
  /// tracking after the app has ended.
  static func launch() {
    BackgroundThread.shared.run { Sessions.shared.launch() }
  }
}

/// A session: the engine of the isolate that started it (-1 when unknown)
/// and the id that isolate gave it.
struct SessionKey: Hashable {
  let engine: Int
  let id: Int
}

/// The settings of a session, stored for the tracking after the app has
/// ended.
struct TrackingConfig: Codable, Equatable {
  var accuracy: Int
  var distanceFilter: Double
  var activityType: Int
  var pausesAutomatically: Bool
  var showsIndicator: Bool
  /// Whether positions waiting for the handler are kept on the device.
  var persistPending: Bool
  /// The position filter, which Dart applies to the positions of the
  /// tracking after the app has ended: meters, microseconds and meters per
  /// second; nil for no limit.
  var maxAccuracy: Double?
  var maxAge: Int?
  var maxSpeed: Double?

  init(
    accuracy: Int, distanceFilter: Double, activityType: Int, pausesAutomatically: Bool,
    showsIndicator: Bool, persistPending: Bool
  ) {
    self.accuracy = accuracy
    self.distanceFilter = distanceFilter
    self.activityType = activityType
    self.pausesAutomatically = pausesAutomatically
    self.showsIndicator = showsIndicator
    self.persistPending = persistPending
  }

  /// Settings stored before `persistPending` existed read as false.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    accuracy = try c.decode(Int.self, forKey: .accuracy)
    distanceFilter = try c.decode(Double.self, forKey: .distanceFilter)
    activityType = try c.decode(Int.self, forKey: .activityType)
    pausesAutomatically = try c.decode(Bool.self, forKey: .pausesAutomatically)
    showsIndicator = try c.decode(Bool.self, forKey: .showsIndicator)
    persistPending = try c.decodeIfPresent(Bool.self, forKey: .persistPending) ?? false
    // Settings stored by 0.1.0 have no filter.
    maxAccuracy = try c.decodeIfPresent(Double.self, forKey: .maxAccuracy)
    maxAge = try c.decodeIfPresent(Int.self, forKey: .maxAge)
    maxSpeed = try c.decodeIfPresent(Double.self, forKey: .maxSpeed)
  }

  /// Sets the position filter; values of 0 or less are no limit.
  mutating func setFilter(maxAccuracy: Double, maxAge: Int, maxSpeed: Double) {
    self.maxAccuracy = maxAccuracy > 0 ? maxAccuracy : nil
    self.maxAge = maxAge > 0 ? maxAge : nil
    self.maxSpeed = maxSpeed > 0 ? maxSpeed : nil
  }

  /// The position filter as the `filter` of a Dart event (see
  /// `decodeEvent`), or nil when it filters nothing.
  var filterFields: [String: Any]? {
    var fields: [String: Any] = [:]
    if let maxAccuracy { fields["maxAccuracy"] = maxAccuracy }
    if let maxAge { fields["maxAge"] = maxAge }
    if let maxSpeed { fields["maxSpeed"] = maxSpeed }
    return fields.isEmpty ? nil : fields
  }
}

/// Whether `Info.plist` lists the `location` background mode. Setting
/// `allowsBackgroundLocationUpdates` without it raises an exception.
func hasLocationBackgroundMode() -> Bool {
  let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
  return modes?.contains("location") ?? false
}

/// Whether the app may use location.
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

/// The `desiredAccuracy` for an accuracy code.
func desiredAccuracy(_ code: Int) -> CLLocationAccuracy {
  switch code {
  case 0: return kCLLocationAccuracyThreeKilometers
  case 1: return kCLLocationAccuracyKilometer
  case 2: return kCLLocationAccuracyHundredMeters
  case 3: return kCLLocationAccuracyNearestTenMeters
  default: return kCLLocationAccuracyBest
  }
}

/// The running sessions and the tracking after the app has ended. Used on
/// `BackgroundThread` only.
final class Sessions {
  static let shared = Sessions()

  private struct Entry {
    let keeper: Keeper
    let port: SessionPort
    /// Higher for a session that started later.
    let order: Int
  }

  private var entries: [SessionKey: Entry] = [:]
  private var nextOrder = 0
  private var tracker: Tracker?
  /// Creates the manager of a session; tests replace it.
  var makeManager: () -> CLLocationManager = { CLLocationManager() }

  /// The session that started last.
  private var newest: Entry? { entries.values.max { $0.order < $1.order } }

  var isRunning: Bool { !entries.isEmpty || tracker != nil }

  func start(key: SessionKey, config: TrackingConfig, port: SessionPort) {
    let keeper = Keeper(config: config, manager: makeManager())
    if let refused = refusal(keeper) {
      port.send(refused)
      return
    }
    // A session with the same key that is still running (an isolate without
    // an engine id reusing an id) is replaced. Only once this one can start:
    // isolates without an engine id share engine -1, so the key may be
    // another running isolate's.
    entries.removeValue(forKey: key)?.keeper.stop()
    Store.shared.setActive(config)
    // A new session takes over from the tracking after the app has ended.
    stopTracker()
    nextOrder += 1
    entries[key] = Entry(keeper: keeper, port: port, order: nextOrder)
    keeper.onPermissionLost = { [weak self, weak keeper] in
      guard let self, let keeper else { return }
      self.permissionLost(key: key, keeper: keeper)
    }
    keeper.start()
    port.send(.started)
  }

  /// "Always" is gone while the session runs (or it started while location
  /// services were off, without it): the session ends with code 7, or 1
  /// without any location permission.
  private func permissionLost(key: SessionKey, keeper: Keeper) {
    guard let entry = entries[key], entry.keeper === keeper else { return }
    entries.removeValue(forKey: key)
    keeper.stop()
    if let newest {
      goOn(with: newest)
    } else {
      Store.shared.recordEnd("permissionMissing")
    }
    entry.port.send(
      isAuthorized(keeper.authorization) ? .backgroundPermissionMissing : .permissionMissing)
  }

  /// Why a session with [keeper] cannot start, or nil if it can.
  private func refusal(_ keeper: Keeper) -> SessionCode? {
    guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil
    else { return .missingUsageDescription }
    guard hasLocationBackgroundMode() else { return .backgroundModeMissing }
    // Location services off is not an error: the watch waits for them. The
    // authorization then reads as denied, so it is checked only while they
    // are on.
    if CLLocationManager.locationServicesEnabled() {
      guard isAuthorized(keeper.authorization) else { return .permissionMissing }
      guard keeper.authorization == .authorizedAlways else { return .backgroundPermissionMissing }
    }
    guard Store.shared.handler != 0 else { return .handlerMissing }
    return nil
  }

  func update(
    key: SessionKey, accuracy: Int, distanceFilter: Double, activityType: Int,
    pausesAutomatically: Bool, maxAccuracy: Double, maxAge: Int, maxSpeed: Double
  ) {
    guard let entry = entries[key] else { return }
    entry.keeper.update(
      accuracy: accuracy, distanceFilter: distanceFilter, activityType: activityType,
      pausesAutomatically: pausesAutomatically, maxAccuracy: maxAccuracy, maxAge: maxAge,
      maxSpeed: maxSpeed)
    if entry.order == newest?.order { Store.shared.setActive(entry.keeper.config) }
  }

  func stop(key: SessionKey) {
    guard let entry = entries.removeValue(forKey: key) else { return }
    entry.keeper.stop()
    // The watch ended as asked: no tracking after the app has ended for it.
    restoreActive()
  }

  /// Stores the settings of the newest session that still runs, or none:
  /// the last one has ended as asked.
  private func restoreActive() {
    if let newest {
      goOn(with: newest)
    } else {
      Store.shared.recordEnd("stopped")
    }
  }

  /// Another session has ended, and [entry] is the newest that still runs:
  /// the tracking after the app has ended uses its settings.
  private func goOn(with entry: Entry) {
    Store.shared.setActive(entry.keeper.config)
    entry.keeper.monitorAgain()
  }

  func detach(engine: Int) {
    var removed = false
    for (key, entry) in entries where key.engine == engine {
      entries.removeValue(forKey: key)
      entry.keeper.stop()
      removed = true
    }
    Delivery.shared.removeReceivers(engine: engine)
    guard removed else { return }
    if let newest {
      goOn(with: newest)
    } else {
      // The isolate is gone while it ran the last session: the tracking goes
      // on without it.
      startTracker()
    }
  }

  func stopAll() {
    let ended = entries.values
    entries.removeAll()
    for entry in ended {
      entry.keeper.stop()
      entry.port.send(.stopped)
    }
    Store.shared.recordStop()
    stopTracker()
    Delivery.shared.clear()
  }

  func launch() {
    // Positions kept on the device before the app ended go to the handler.
    Delivery.shared.persist = Store.shared.active?.persistPending ?? false
    Delivery.shared.loadPending()
    if entries.isEmpty && tracker == nil { startTracker() }
  }

  /// Starts the tracking after the app has ended, if its settings are
  /// stored.
  private func startTracker() {
    guard tracker == nil, let config = Store.shared.active, hasLocationBackgroundMode() else {
      return
    }
    Delivery.shared.persist = config.persistPending
    let started = Tracker(config: config) { [weak self] in self?.permissionLost() }
    // Without "always" any more (with location services on, which also read
    // as no permission), the tracking cannot go on.
    if CLLocationManager.locationServicesEnabled()
      && CLLocationManager().authorizationStatus != .authorizedAlways
    {
      Store.shared.recordEnd("permissionMissing")
      return
    }
    tracker = started
    started.start()
  }

  private func permissionLost() {
    stopTracker()
    Store.shared.recordEnd("permissionMissing")
  }

  private func stopTracker() {
    guard let running = tracker else { return }
    tracker = nil
    running.stop()
    Delivery.shared.trackingEnded()
  }
}

/// Keeps the app running in the background for one session. Used on
/// `BackgroundThread` only.
final class Keeper: NSObject, CLLocationManagerDelegate {
  private let manager: CLLocationManager
  private(set) var config: TrackingConfig
  /// `CLBackgroundActivitySession` (iOS 17+) and `CLServiceSession`
  /// (iOS 18+), typed `AnyObject` so that the class builds for iOS 15.
  private var activitySession: AnyObject?
  private var serviceSession: AnyObject?
  /// Checks "always" again shortly before reporting it gone.
  private var permissionCheck: Timer?
  /// Called when "always" is gone, with location services on.
  var onPermissionLost: (() -> Void)?

  init(config: TrackingConfig, manager: CLLocationManager) {
    self.config = config
    self.manager = manager
  }

  var authorization: CLAuthorizationStatus { manager.authorizationStatus }

  func start() {
    // Asks for as little as possible: the watch of package:whereabouts sets
    // the accuracy. iOS keeps the app running while this manager updates,
    // and the watch's managers keep receiving positions meanwhile.
    // Every 100 m moves the region that starts the app again, which needs
    // fixes precise enough for a 150 m region.
    manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    manager.distanceFilter = 100
    configure()
    manager.allowsBackgroundLocationUpdates = true
    manager.showsBackgroundLocationIndicator = config.showsIndicator
    manager.delegate = self
    manager.startUpdatingLocation()
    // iOS starts the app again for a significant change after it has ended.
    manager.startMonitoringSignificantLocationChanges()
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
    serviceSession = startService(serviceSession, manager.authorizationStatus)
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    startServiceSession()
    checkPermission()
  }

  /// Reports "always" gone, with location services on (off, the
  /// authorization reads as denied). Right after they are turned back on,
  /// the authorization may not read as granted yet, so the answer is
  /// confirmed a second later, as the watch of package:whereabouts does.
  private func checkPermission() {
    guard permissionCheck == nil, permissionMissing else { return }
    let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
      guard let self else { return }
      self.permissionCheck = nil
      if self.permissionMissing {
        self.onPermissionLost?()
      } else {
        // Granted after all: the service session it may not have started.
        self.startServiceSession()
      }
    }
    RunLoop.current.add(timer, forMode: .default)
    permissionCheck = timer
  }

  private var permissionMissing: Bool {
    CLLocationManager.locationServicesEnabled() && manager.authorizationStatus != .authorizedAlways
  }

  func update(
    accuracy: Int, distanceFilter: Double, activityType: Int, pausesAutomatically: Bool,
    maxAccuracy: Double, maxAge: Int, maxSpeed: Double
  ) {
    config.accuracy = accuracy
    config.distanceFilter = distanceFilter
    config.activityType = activityType
    config.pausesAutomatically = pausesAutomatically
    config.setFilter(maxAccuracy: maxAccuracy, maxAge: maxAge, maxSpeed: maxSpeed)
    configure()
  }

  /// Asks for the significant changes again after another session has ended:
  /// iOS keeps one registration for the whole app, and a manager that stops
  /// ends it for all of them.
  func monitorAgain() {
    manager.startMonitoringSignificantLocationChanges()
  }

  func stop() {
    permissionCheck?.invalidate()
    permissionCheck = nil
    onPermissionLost = nil
    manager.delegate = nil
    manager.stopUpdatingLocation()
    manager.stopMonitoringSignificantLocationChanges()
    manager.allowsBackgroundLocationUpdates = false
    endSessions(activitySession, serviceSession)
    activitySession = nil
    serviceSession = nil
  }

  private func configure() {
    manager.activityType = clActivityType(config.activityType)
    manager.pausesLocationUpdatesAutomatically = config.pausesAutomatically
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    // The positions come from the watch; the region follows.
    if let last = locations.last { ResumeRegion.update(manager, around: last) }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    // The watch reports errors.
  }
}

/// The service session for [status] if there is none yet ([current]) and
/// the app has permission: "always" with "always" permission, else "when in
/// use". Without permission, a service session can show the prompt.
func startService(_ current: AnyObject?, _ status: CLAuthorizationStatus) -> AnyObject? {
  guard current == nil, isAuthorized(status) else { return current }
  if #available(iOS 18.0, *) {
    return CLServiceSession(authorization: status == .authorizedAlways ? .always : .whenInUse)
  }
  return nil
}

/// Ends a background activity session and a service session.
func endSessions(_ activity: AnyObject?, _ service: AnyObject?) {
  if #available(iOS 17.0, *) {
    (activity as? CLBackgroundActivitySession)?.invalidate()
  }
  if #available(iOS 18.0, *) {
    (service as? CLServiceSession)?.invalidate()
  }
}

/// A thread with a run loop that owns the location managers of the plugin,
/// so Core Location delivers their delegate calls there instead of on the
/// main thread.
final class BackgroundThread: Thread {
  static let shared: BackgroundThread = {
    let thread = BackgroundThread()
    thread.name = "whereabouts_tracking_always"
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
