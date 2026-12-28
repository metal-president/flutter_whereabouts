import CoreLocation
import Foundation
import UIKit

/// `Dart_PostCObject` (`NativeApi.postCObject` in Dart): posts a message to a
/// Dart port from any thread. A post to a closed port is dropped, so a message
/// for an isolate that is gone (after a hot restart) never reaches it.
public typealias DartPost = @convention(c) (Int64, UnsafeMutableRawPointer?) -> Int8

/// Bytes allocated for a `Dart_CObject`: more than the struct takes on a
/// 64-bit platform.
let dartCObjectSize = 64

/// Result codes of a request.
enum ResultCode: Int {
  case ok = 0
  case permissionMissing = 1
  case unavailable = 2
  case limit = 3
  case timeout = 4
  case failed = 5
}

/// A Dart port. Each message is the UTF-8 bytes of a JSON object.
struct DartPort {
  let port: Int64
  let post: DartPost

  /// Sends a request result: `code` (`ResultCode`) and the other fields of
  /// [fields].
  func result(_ code: ResultCode, _ fields: [String: Any] = [:]) {
    var object = fields
    object["code"] = code.rawValue
    send(object)
  }

  /// Posts [object] as JSON.
  func send(_ object: [String: Any]) {
    // JSONSerialization raises an Objective-C exception (which Swift cannot
    // catch) for values it cannot encode, so check first.
    let data =
      JSONSerialization.isValidJSONObject(object)
      ? (try? JSONSerialization.data(withJSONObject: object)) : nil
    var bytes = [UInt8](data ?? Data(#"{"code":5,"message":"Encoding failed."}"#.utf8))
    bytes.withUnsafeMutableBytes { buffer in
      // A Dart_CObject of type Dart_CObject_kTypedData (7) holding
      // Dart_TypedData_kUint8 (2) values; Dart copies it before
      // Dart_PostCObject returns. The header of the Dart SDK is not visible
      // here, so the struct is laid out by hand for the 64-bit ABI: type
      // (int32) at 0, then the value union at 8, whose as_typed_data holds
      // type (int32) at 8, length (intptr_t, in elements) at 16 and values
      // (pointer) at 24. All of the allocation is zeroed, so nothing past the
      // fields used is left undefined.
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

/// Geofencing with Core Location region monitoring, called from Dart through
/// FFIgen bindings.
///
/// Every request ends with exactly one result, posted to the port it names
/// (`port`, posted with `post`), at the latest after 10 seconds. Requests and
/// events are handled on `GeofenceThread`. Only the authorization status is
/// read; no authorization is ever requested, and the "always" request APIs
/// are not referenced.
///
/// Events are kept in a file until Dart acknowledges them, and go to one
/// receiver at a time: a receiver of an app isolate if there is one, else
/// the background isolate, which this bridge starts (through the plugin) when
/// a handler is stored.
@objc(WhereaboutsGeofenceBridge)
public final class WhereaboutsGeofenceBridge: NSObject {
  /// Starts the background isolate with the dispatcher's callback handle, on
  /// the main thread; returns false if it could not start. Set by the plugin.
  public static var startBackground: ((Int64) -> Bool)?

  /// Ends the background isolate, on the main thread. Set by the plugin.
  public static var stopBackground: (() -> Void)?

  /// What geofencing can do: `capabilities` with `unavailableReason`,
  /// `maxGeofences`, `maxRadius`, `supportsDwell` and
  /// `requiresBackgroundPermission`.
  @objc public static func capabilities(_ port: Int64, post: DartPost) {
    let done = DartPort(port: port, post: post)
    GeofenceThread.shared.run { GeofenceService.shared.capabilities(done) }
  }

  /// Registers the geofences of the JSON array [json] (`id`, `latitude`,
  /// `longitude`, `radius`, `enter`, `exit`, `initialTrigger`), replacing
  /// those with the same ids. All or none.
  @objc public static func add(_ json: String, port: Int64, post: DartPost) {
    let done = DartPort(port: port, post: post)
    GeofenceThread.shared.run { GeofenceService.shared.add(json, done) }
  }

  /// Removes the geofences whose ids are in the JSON array [json].
  @objc public static func remove(_ json: String, port: Int64, post: DartPost) {
    let done = DartPort(port: port, post: post)
    GeofenceThread.shared.run { GeofenceService.shared.remove(json, done) }
  }

  /// Removes every geofence of this package.
  @objc public static func removeAll(_ port: Int64, post: DartPost) {
    let done = DartPort(port: port, post: post)
    GeofenceThread.shared.run { GeofenceService.shared.removeAll(done) }
  }

  /// Sets the rotation mode (`nearest`, `newest` or `none`) and chooses the
  /// monitored geofences again. `none` with more geofences than iOS allows
  /// fails with code 3, and the mode stays.
  @objc public static func setRotation(_ mode: String, port: Int64, post: DartPost) {
    let done = DartPort(port: port, post: post)
    GeofenceThread.shared.run { GeofenceService.shared.setRotation(mode, done) }
  }

  /// The rotation mode: `rotation`.
  @objc public static func rotation(_ port: Int64, post: DartPost) {
    let done = DartPort(port: port, post: post)
    GeofenceThread.shared.run { GeofenceService.shared.rotation(done) }
  }

  /// The registered geofences: `geofences`, in the format of `add`.
  @objc public static func registered(_ port: Int64, post: DartPost) {
    let done = DartPort(port: port, post: post)
    GeofenceThread.shared.run { GeofenceService.shared.registered(done) }
  }

  /// Sends events to `port` until `stopReceiving(receiver)` or
  /// `detach(engine)`. Each message is an event: `seq`, `id`, `transition`
  /// (`enter` or `exit`), `timestamp` (milliseconds since 1970) and an
  /// optional `location` (`latitude`, `longitude`, `accuracy`, `timestamp`).
  ///
  /// - Parameters:
  ///   - receiver: a number the caller chose for this receiver.
  ///   - engine: the engine of the calling isolate
  ///     (`PlatformDispatcher.engineId`), or -1.
  ///   - headless: whether the caller is the background isolate.
  @objc public static func startReceiving(
    _ receiver: Int, engine: Int, headless: Bool, port: Int64, post: DartPost
  ) {
    let target = DartPort(port: port, post: post)
    GeofenceThread.shared.run {
      GeofenceService.shared.startReceiving(
        receiver, engine: engine, headless: headless, port: target)
    }
  }

  /// Stops sending events to [receiver]; the events it has not acknowledged
  /// go to another receiver. From the background isolate: it did not find the
  /// stored handler, so it is ended.
  @objc public static func stopReceiving(_ receiver: Int) {
    GeofenceThread.shared.run { GeofenceService.shared.stopReceiving(receiver) }
  }

  /// Forgets the event [seq]: Dart has handled it.
  @objc public static func acknowledge(_ seq: Int) {
    GeofenceThread.shared.run { GeofenceService.shared.acknowledge(seq) }
  }

  /// Stores the callback handles of the Dart dispatcher and handler; 0 and 0
  /// clear them.
  @objc public static func storeHandles(_ dispatcher: Int64, handler: Int64) {
    GeofenceThread.shared.run {
      GeofenceService.shared.storeHandles(dispatcher: dispatcher, handler: handler)
    }
  }

  /// The stored handler's callback handle, or 0.
  @objc public static func handlerHandle() -> Int64 {
    var handle: Int64 = 0
    GeofenceThread.shared.sync { handle = GeofenceService.shared.handlerHandle }
    return handle
  }

  /// Drops the receivers of [engine]: the isolate behind them is gone (the
  /// engine went away, or a hot restart replaced the isolate). Their events
  /// go to another receiver.
  @objc public static func detach(_ engine: Int) {
    GeofenceThread.shared.sync { GeofenceService.shared.detach(engine: engine) }
  }

  /// Called when the app has finished launching, also when iOS launches it in
  /// the background for a region event: sets up the delegate that receives
  /// the events, and delivers the events kept from before. In the
  /// foreground, the app's isolate gets a few seconds to start receiving
  /// before the background isolate is started for them.
  @objc public static func launch(_ inBackground: Bool) {
    GeofenceThread.shared.run { GeofenceService.shared.launch(inBackground: inBackground) }
  }
}

/// The thread with a run loop on which the location manager lives and its
/// delegate is called.
final class GeofenceThread: Thread {
  static let shared: GeofenceThread = {
    let thread = GeofenceThread()
    thread.name = "whereabouts.geofence"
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

  /// Runs [block] on this thread after [seconds].
  func after(_ seconds: TimeInterval, _ block: @escaping () -> Void) -> Timer {
    let timer = Timer(timeInterval: seconds, repeats: false) { _ in block() }
    run { RunLoop.current.add(timer, forMode: .default) }
    return timer
  }
}

/// A geofence as stored and as exchanged with Dart.
struct GeofenceSpec {
  let id: String
  let latitude: Double
  let longitude: Double
  let radius: Double
  let enter: Bool
  let exit: Bool
  let initialTrigger: Bool
  /// The exit check: whether exits are checked, the margin in meters, how
  /// long a precise position is waited for, and whether an exit is reported
  /// when none comes.
  let checkExit: Bool
  let checkMargin: Double
  let checkTimeout: TimeInterval
  let reportIfUnknown: Bool
  /// When it was last added, also with the same content: the order of the
  /// geofences for the rotation, and which add stored it.
  var order: Int
  /// When its content was last set: an exit check counts only for the
  /// geofence it checked, not for another one that replaced it meanwhile.
  /// Not stored: no check outlives the process.
  var generation: Int
  /// The last transition, also one not reported to the app, or nil if none
  /// came since it was added or replaced. An exit counts once its check is
  /// done.
  var reported: String?
  /// When the last enter came and the last exit was reported (or told by a
  /// state), in seconds since 1970, or 0: iOS may report the same one again
  /// after it. Counts only for the one in [reported].
  var enterTime: TimeInterval = 0
  var exitTime: TimeInterval = 0
  /// Whether the app got the last enter since this was added. Not stored: for
  /// an add that fails.
  var isEnterTold = false
  /// Whether its region was started before the first unlock, when iOS did not
  /// have it. Not stored.
  var isNewWhileLocked = false

  init?(_ v: [String: Any]) {
    guard let id = v["id"] as? String, !id.isEmpty, id.count <= 100,
      !id.hasPrefix(Rotation.reservedPrefix),
      let latitude = (v["latitude"] as? NSNumber)?.doubleValue,
      let longitude = (v["longitude"] as? NSNumber)?.doubleValue,
      let radius = (v["radius"] as? NSNumber)?.doubleValue,
      CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)),
      radius > 0, radius.isFinite
    else { return nil }
    self.id = id
    self.latitude = latitude
    self.longitude = longitude
    self.radius = radius
    enter = v["enter"] as? Bool ?? false
    exit = v["exit"] as? Bool ?? false
    initialTrigger = v["initialTrigger"] as? Bool ?? false
    let check = v["exitCheck"] as? [String: Any]
    checkExit = check != nil
    let margin = (check?["margin"] as? NSNumber)?.doubleValue ?? 0
    checkMargin = margin.isFinite ? min(max(margin, 0), 1000) : 0
    let millis = (check?["timeoutMillis"] as? NSNumber)?.doubleValue ?? 20_000
    checkTimeout = min(max(millis.isFinite ? millis : 20_000, 5_000), 25_000) / 1000
    reportIfUnknown = check?["reportIfUnknown"] as? Bool ?? true
    order = (v["order"] as? NSNumber)?.intValue ?? 0
    generation = order
    reported = v["reported"] as? String
    enterTime = (v["enterTime"] as? NSNumber)?.doubleValue ?? 0
    exitTime = (v["exitTime"] as? NSNumber)?.doubleValue ?? 0
  }

  /// Whether an enter is to be reported if the device is inside, when added
  /// again with the same content: if it did not come already.
  var wantsInitialEnter: Bool { initialTrigger && enter && reported != "enter" }

  /// Whether [other] has the same content: everything but when it was added
  /// and what came since.
  /// Numbers may differ in the last digits: some do after being stored as
  /// JSON.
  func hasContent(of other: GeofenceSpec) -> Bool {
    func equal(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 * max(1, abs(a)) }
    return id == other.id && equal(latitude, other.latitude) && equal(longitude, other.longitude)
      && equal(radius, other.radius) && enter == other.enter && exit == other.exit
      && initialTrigger == other.initialTrigger && checkExit == other.checkExit
      && equal(checkMargin, other.checkMargin) && equal(checkTimeout, other.checkTimeout)
      && reportIfUnknown == other.reportIfUnknown
  }

  var json: [String: Any] {
    var json: [String: Any] = [
      "id": id, "latitude": latitude, "longitude": longitude, "radius": radius,
      "enter": enter, "exit": exit, "initialTrigger": initialTrigger, "dwellMillis": -1,
      "exitCheck": checkExit
        ? [
          "margin": checkMargin, "timeoutMillis": Int((checkTimeout * 1000).rounded()),
          "reportIfUnknown": reportIfUnknown,
        ] as [String: Any] : NSNull(),
      "order": order,
    ]
    json["reported"] = reported
    if enterTime > 0 { json["enterTime"] = enterTime }
    if exitTime > 0 { json["exitTime"] = exitTime }
    return json
  }

  var region: CLCircularRegion {
    let region = CLCircularRegion(
      center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
      radius: radius, identifier: GeofenceService.prefix + id)
    // Both, also when not reported to the app: to know where the device is
    // when the geofence is added again.
    region.notifyOnEntry = true
    region.notifyOnExit = true
    return region
  }

  /// The region that tells when the device goes on from between the border and
  /// the margin while the exit is held back: iOS told that it left the
  /// geofence and will not say so again.
  func watch(radius: Double) -> CLCircularRegion {
    let region = CLCircularRegion(
      center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
      radius: radius, identifier: GeofenceService.watchPrefix + id)
    region.notifyOnEntry = false
    region.notifyOnExit = true
    return region
  }

  /// The distance from [location] to the border; negative inside.
  func edge(_ location: CLLocation) -> Double {
    location.distance(from: CLLocation(latitude: latitude, longitude: longitude)) - radius
  }
}

/// Chooses which geofences iOS monitors when there are more than it allows,
/// by the app's rotation mode: `nearest`, the ones nearest to the device,
/// plus a boundary region around the device that reaches the nearest geofence
/// left out (leaving the boundary is the cue to choose again, so a geofence
/// left out cannot be entered unnoticed); `newest`, the ones added last;
/// `none`, no rotation (adding too many fails).
enum Rotation {
  static let nearest = "nearest"
  static let newest = "newest"
  static let none = "none"
  static let modes: Set<String> = [nearest, newest, none]

  /// The identifier of the boundary region.
  static let boundaryId = "whereabouts_geofence:boundary"

  /// Geofence ids starting with this are reserved for the package.
  static let reservedPrefix = "whereabouts_geofence:"

  /// The smallest boundary radius in meters: smaller regions trigger badly.
  static let minBoundary: Double = 100

  /// The largest boundary radius in meters.
  static let maxBoundary: Double = 100_000

  /// The ids to monitor and the boundary region (nil when every geofence
  /// fits, for other modes than `nearest`, or when no position is known: then
  /// the first ones in [all] are chosen). [all] is in the order of adding.
  ///
  /// The exit of those in [held] is still to come although the device may be
  /// outside, and each wants one more region for that. When it has to leave
  /// some out anyway, `nearest` chooses them first and leaves out more for
  /// that, but none which is held or which the device is in. When all fit,
  /// none is left out for that.
  static func select(
    _ all: [GeofenceSpec], available: Int, position: CLLocation?, mode: String,
    held: Set<String>
  ) -> (ids: [String], boundary: CLCircularRegion?) {
    if all.count <= available { return (all.map(\.id), nil) }
    if mode == newest { return (all.suffix(max(available, 0)).map(\.id), nil) }
    if mode != nearest { return (all.prefix(max(available, 0)).map(\.id), nil) }
    // One region is kept for the boundary.
    let slots = max(available - 1, 0)
    guard let position else {
      let order = all.filter { held.contains($0.id) } + all.filter { !held.contains($0.id) }
      return (order.prefix(slots).map(\.id), nil)
    }
    let extra = held.count
    let order = all.map { spec -> (spec: GeofenceSpec, rank: Int, edge: Double) in
      let edge = spec.edge(position)
      // Entered last: its exit is to come, also when the position is outside
      // already.
      let isKept = extra > 0 && (edge <= 0 || spec.reported == "enter")
      return (spec, held.contains(spec.id) ? 0 : isKept ? 1 : 2, edge)
    }.sorted { ($0.rank, $0.edge) < ($1.rank, $1.edge) }
    let keep = order.filter { $0.rank < 2 }.count
    let count = max(slots - extra, min(keep, slots))
    let reach = order[count...].map(\.edge).min() ?? maxBoundary
    let radius = min(max(reach, minBoundary), maxBoundary)
    let boundary = CLCircularRegion(
      center: position.coordinate, radius: radius, identifier: boundaryId)
    boundary.notifyOnEntry = false
    boundary.notifyOnExit = true
    return (order.prefix(count).map(\.spec.id), boundary)
  }
}

/// Asks for one position with an accuracy and a timeout, or nil.
typealias PositionRequest = (
  _ accuracy: CLLocationAccuracy, _ timeout: TimeInterval, _ done: @escaping (CLLocation?) -> Void
) -> Void

/// One fresh position from `requestLocation()`, or nil after [timeout].
/// Used on `GeofenceThread`.
final class OneShot: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var done: ((CLLocation?) -> Void)?
  private var timer: Timer?
  private static var running: [OneShot] = []

  static func request(
    _ accuracy: CLLocationAccuracy, _ timeout: TimeInterval, _ done: @escaping (CLLocation?) -> Void
  ) {
    let shot = OneShot()
    shot.done = done
    running.append(shot)
    shot.manager.delegate = shot
    shot.manager.desiredAccuracy = accuracy
    shot.timer = GeofenceThread.shared.after(timeout) { [weak shot] in shot?.finish(nil) }
    shot.manager.requestLocation()
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    finish(locations.last(where: { $0.horizontalAccuracy >= 0 }))
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    // kCLErrorLocationUnknown: Core Location keeps trying until the timeout.
    if (error as? CLError)?.code == .locationUnknown { return }
    finish(nil)
  }

  private func finish(_ location: CLLocation?) {
    guard let done else { return }
    self.done = nil
    timer?.invalidate()
    manager.delegate = nil
    OneShot.running.removeAll { $0 === self }
    done(location)
  }
}

/// Background time from iOS while a check runs after an event: iOS gives an
/// app launched for a region event only a few seconds otherwise. Uses
/// UIApplication on the main thread only.
final class BackgroundTime {
  private var task = UIBackgroundTaskIdentifier.invalid

  init() {
    DispatchQueue.main.async {
      self.task = UIApplication.shared.beginBackgroundTask(withName: "whereabouts_geofence") {
        self.endNow()
      }
    }
  }

  /// Gives the time back; later calls do nothing.
  func end() {
    DispatchQueue.main.async { self.endNow() }
  }

  private func endNow() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}

/// What iOS reported while the stored geofences could not be read.
struct EarlyCrossing {
  let region: CLRegion
  /// The geofence, or nil for the boundary of the rotation.
  let id: String?
  let isEntry: Bool
  let time: Date
  /// When iOS last reported it.
  private(set) var lastTime: Date
  /// The last position Core Location knew then.
  private(set) var location: CLLocation?
  /// Of those known when iOS reported it, the one farthest outside of the
  /// region, less its accuracy.
  private(set) var outermost: CLLocation?

  init(region: CLRegion, id: String?, isEntry: Bool, time: Date, location: CLLocation?) {
    self.region = region
    self.id = id
    self.isEntry = isEntry
    self.time = time
    lastTime = time
    self.location = location
    outermost = location
  }

  /// iOS reported it again at [time], and Core Location knew [position] then.
  mutating func reportedAgain(_ position: CLLocation?, at time: Date) {
    lastTime = time
    guard let position else { return }
    location = position
    if distanceOutside(position) >= distanceOutside(outermost) { outermost = position }
  }

  private func distanceOutside(_ position: CLLocation?) -> Double {
    guard let position, position.horizontalAccuracy >= 0,
      time.timeIntervalSince(position.timestamp) < 30, let circle = region as? CLCircularRegion
    else { return -.infinity }
    let center = CLLocation(latitude: circle.center.latitude, longitude: circle.center.longitude)
    return position.distance(from: center) - circle.radius - position.horizontalAccuracy
  }
}

/// The state kept across launches, in a JSON file in Application Support:
/// the geofences, the events not yet acknowledged and the callback handles.
final class GeofenceStore {
  static let maxEvents = 100

  var geofences: [String: GeofenceSpec] = [:]
  var events: [[String: Any]] = []
  var nextSeq = 1
  var nextOrder = 1
  /// The rotation mode.
  var rotation = Rotation.nearest
  /// The geofences whose exit the check did not confirm: the device counts as
  /// inside, so the next enter is not reported.
  var heldExits: Set<String> = []
  /// Regions started again whose state is not known yet: those that iOS lost,
  /// started again with the app, and those asked for by an add of the same
  /// geofence. The next add of the same geofence asks for their state.
  var startedAgain: Set<String> = []
  /// The geofences that the nearest rotation left out while the device was
  /// outside, or with an initial trigger to come, each until it is chosen and
  /// it is known whether the device is inside. (Empty after an
  /// update from a version that did not store them.)
  var leftOut: Set<String> = []
  var dispatcher: Int64 = 0
  var handler: Int64 = 0

  /// The file exists but could not be read (before the first unlock after a
  /// restart): it is not overwritten until it can be.
  private(set) var unreadable = false

  /// Whether the file was read since this was set to false.
  var loaded = false

  /// What came while the file could not be read, in order. Only in memory.
  var early: [EarlyCrossing] = []

  /// A new event number. Numbers follow the clock, so they never repeat
  /// numbers kept in a file that could not be read at the time.
  func takeSeq() -> Int {
    let seq = max(nextSeq, Int(Date().timeIntervalSince1970 * 1000))
    nextSeq = seq + 1
    return seq
  }

  private let url: URL?

  /// Where the state is kept; tests use another file.
  static let defaultUrl: URL? = {
    guard
      let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        .first
    else { return nil }
    return dir.appendingPathComponent("whereabouts_geofence", isDirectory: true)
      .appendingPathComponent("state.json")
  }()

  init(url: URL? = GeofenceStore.defaultUrl) {
    self.url = url
    load()
  }

  private func load() {
    guard let url else { return }
    guard FileManager.default.fileExists(atPath: url.path) else {
      unreadable = false
      return
    }
    guard let data = try? Data(contentsOf: url) else {
      unreadable = true
      return
    }
    unreadable = false
    loaded = true
    // A damaged file counts as empty.
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return
    }
    var stored: [String: GeofenceSpec] = [:]
    for item in object["geofences"] as? [[String: Any]] ?? [] {
      if let spec = GeofenceSpec(item) { stored[spec.id] = spec }
    }
    // Merged with what came while the file could not be read.
    geofences = stored.merging(geofences) { old, new in
      guard new.hasContent(of: old) else { return new }
      var new = new
      new.reported = new.reported ?? old.reported
      // Not known what happened while iOS did not have the region.
      if !new.isNewWhileLocked {
        new.enterTime = max(new.enterTime, old.enterTime)
        new.exitTime = max(new.exitTime, old.exitTime)
      }
      return new
    }
    events = (object["events"] as? [[String: Any]] ?? []) + events
    nextSeq = max(nextSeq, (object["nextSeq"] as? NSNumber)?.intValue ?? 1)
    nextOrder = max(nextOrder, (object["nextOrder"] as? NSNumber)?.intValue ?? 1)
    // Not of a geofence replaced meanwhile. An exit that came ended it.
    let same = Set(
      stored.filter { id, old in geofences[id].map(old.hasContent(of:)) ?? false }.keys)
    heldExits.formUnion(same.intersection(object["heldExits"] as? [String] ?? []))
    heldExits = heldExits.filter { geofences[$0]?.reported != "exit" }
    startedAgain.formUnion(same.intersection(object["startedAgain"] as? [String] ?? []))
    leftOut.formUnion(same.intersection(object["leftOut"] as? [String] ?? []))
    if let mode = object["rotation"] as? String, Rotation.modes.contains(mode) {
      rotation = mode
    }
    if dispatcher == 0 {
      dispatcher = (object["dispatcher"] as? NSNumber)?.int64Value ?? 0
      handler = (object["handler"] as? NSNumber)?.int64Value ?? 0
    }
  }

  /// Reads the file if it could not be read so far.
  func retryLoad() {
    if unreadable { load() }
  }

  func save() {
    guard let url else { return }
    if unreadable {
      load()
      if unreadable { return }
    }
    if events.count > GeofenceStore.maxEvents {
      events.removeFirst(events.count - GeofenceStore.maxEvents)
    }
    let object: [String: Any] = [
      "geofences": geofences.values.map(\.json), "events": events, "nextSeq": nextSeq,
      "nextOrder": nextOrder, "rotation": rotation, "heldExits": Array(heldExits),
      "startedAgain": Array(startedAgain), "leftOut": Array(leftOut),
      "dispatcher": NSNumber(value: dispatcher), "handler": NSNumber(value: handler),
    ]
    guard JSONSerialization.isValidJSONObject(object),
      let data = try? JSONSerialization.data(withJSONObject: object)
    else { return }
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Readable after the first unlock, so that events in the background can
    // be kept.
    try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}

/// A receiver of events: a Dart port of an isolate.
struct Receiver {
  let id: Int
  let engine: Int
  let headless: Bool
  let port: DartPort
  let order: Int
}

/// What is known about one geofence: kept before an add, and put back if that
/// add fails.
struct GeofenceState {
  /// Nil when it was not stored.
  var spec: GeofenceSpec?
  /// Whether its exit is held back, whether the rotation left it out, and
  /// whether the answer to a question is still to come: whether the device
  /// left it if it entered last, else whether it is inside.
  var isHeld = false
  var isLeftOut = false
  var isAsked = false
}

/// An `add` waiting for Core Location to start monitoring its regions.
final class PendingAdd {
  var waiting: Set<String>
  /// The geofences added, as stored.
  let specs: [GeofenceSpec]
  /// The `order` of each of `specs`, by id: tells whether they are still the
  /// stored ones.
  private let orders: [String: Int]
  /// All geofences before, by id. When an earlier add fails, as they would
  /// have been without that one.
  var before: [String: GeofenceState]
  let done: DartPort
  var timer: Timer?

  init(
    specs: [GeofenceSpec], before: [String: GeofenceState], waiting: Set<String>, done: DartPort
  ) {
    self.specs = specs
    orders = Dictionary(specs.map { ($0.id, $0.order) }, uniquingKeysWith: { $1 })
    self.before = before
    self.waiting = waiting
    self.done = done
  }

  /// Whether this add, and no later one, stored [spec].
  func stored(_ spec: GeofenceSpec?) -> Bool {
    guard let spec else { return false }
    return orders[spec.id] == spec.order
  }
}

/// The geofencing state. Used on `GeofenceThread` only.
///
/// The stored geofences are the truth; `sync` brings the regions iOS monitors
/// in line with them. With more geofences than iOS allows, the nearest ones
/// are monitored, plus a boundary region (see `Rotation`); leaving the
/// boundary chooses again.
final class GeofenceService: NSObject, CLLocationManagerDelegate {
  static let shared = GeofenceService()

  /// Starts the identifiers of this package's geofence regions; other regions
  /// of the app are left alone.
  static let prefix = "whereabouts_geofence."

  /// The region limit of iOS for an app.
  static let maxRegions = 20

  /// How many geofences the package keeps.
  static let maxGeofences = 1000

  /// How long a request waits for Core Location.
  static let timeout: TimeInterval = 10

  /// How long the background isolate may run.
  static let backgroundLifetime: TimeInterval = 25

  /// How long after a transition iOS may report the same one again, for
  /// example when it starts the app for it.
  static let twice: TimeInterval = 5 * 60

  /// The identifiers of the regions of `GeofenceSpec.watch` start with this.
  static let watchPrefix = Rotation.reservedPrefix + "margin:"

  /// By how much, in meters, such a region grows at least when iOS tells at
  /// once that the device left it although it did not (see `heldBack`).
  static let wider: Double = 100

  /// Within how many seconds that counts as told at once: iOS may take minutes
  /// to report an exit.
  static let atOnce: TimeInterval = 5 * 60

  private let store: GeofenceStore
  /// Core Location and the clock; tests use their own.
  private let makeManager: () -> CLLocationManager
  private let clock: () -> Date
  private let requestPosition: PositionRequest
  private var manager: CLLocationManager?
  /// The geofences this package has iOS monitor, by id.
  private var monitored: Set<String> = []
  private var hasBoundary = false
  /// Where the device was when the geofences were last chosen: the center of
  /// the boundary. Used when no newer position is known.
  private var lastCenter: CLLocation?
  /// Whether the state of the boundary just started is still to be checked:
  /// a device already outside it (the position was out of date) chooses
  /// again at once, since iOS reports no exit then.
  private var boundaryCheck = false
  /// What came before the first unlock and is handled now: its time and
  /// position count, not those of now.
  private var replayed: EarlyCrossing?
  private var receivers: [Int: Receiver] = [:]
  private var nextOrder = 0
  /// Events sent to a receiver and not yet acknowledged: seq to receiver.
  private var inflight: [Int: Int] = [:]
  private var pendingAdds: [PendingAdd] = []
  /// Regions whose state is asked for once they are monitored: added with
  /// `initialTrigger`, or chosen by the rotation.
  private var pendingInitial: Set<String> = []
  /// Regions started again after iOS lost them, with the device inside
  /// before: their state is asked for, and outside is an exit.
  private var pendingExit: Set<String> = []
  /// The geofences whose exit waits for a position, with the number of the
  /// check, their `generation`, and the exit if it came before the first
  /// unlock. One no longer in it was settled by a
  /// position surely outside, or a later check took its place.
  private var exitChecks:
    [String: (number: Int, generation: Int, early: EarlyCrossing?, told: Date)] = [:]
  private var lastCheck = 0
  /// Regions stopped and started again for an exit held back, until iOS says
  /// that they started: it does not list them meanwhile.
  private var rearming: Set<String> = []
  /// The radius of the regions of `GeofenceSpec.watch` that iOS monitors, by
  /// the id of the geofence.
  private var watches: [String: Double] = [:]
  /// Those whose state is asked for: outside is an exit.
  private var watchAsked: Set<String> = []
  /// When this process last held back an exit with a margin, by id, the radius
  /// of the region then, and whether iOS told at once that the device left it.
  private var heldLast: [String: (time: Date, radius: Double, left: Bool)] = [:]
  private var backgroundRunning = false
  /// The stored handler when the background isolate was started (0 once the
  /// app stores one, or none), and the one that it did not find: in an update
  /// of the app, it was renamed or moved.
  private var backgroundHandler: Int64 = 0
  private var missingHandler: Int64 = 0
  private var backgroundTimer: Timer?
  /// Whether the app has just been opened and its isolate may start receiving.
  private var waitsForApp = false

  var handlerHandle: Int64 { store.handler }

  init(
    store: GeofenceStore = GeofenceStore(),
    makeManager: @escaping () -> CLLocationManager = { CLLocationManager() },
    clock: @escaping () -> Date = { Date() },
    requestPosition: @escaping PositionRequest = OneShot.request
  ) {
    self.store = store
    self.makeManager = makeManager
    self.clock = clock
    self.requestPosition = requestPosition
  }

  /// Creates the location manager on first use, stops the regions of
  /// geofences no longer stored, and brings the rest in line.
  @discardableResult
  private func ensureManager() -> CLLocationManager {
    if let manager { return manager }
    let manager = makeManager()
    self.manager = manager
    manager.delegate = self
    for region in manager.monitoredRegions {
      if region.identifier == Rotation.boundaryId {
        hasBoundary = true
        if let circle = region as? CLCircularRegion {
          lastCenter = CLLocation(
            latitude: circle.center.latitude, longitude: circle.center.longitude)
        }
      } else if let id = ourId(region) {
        monitored.insert(id)
      } else if let id = watchedId(region), let circle = region as? CLCircularRegion {
        watches[id] = circle.radius
      }
    }
    // Without the stored geofences (the file cannot be read before the first
    // unlock), every region is left as it is.
    if store.unreadable { return manager }
    for id in monitored where store.geofences[id] == nil {
      stop(id)
    }
    // Geofences that are missing are monitored again without an initial
    // state: nothing is known about what happened meanwhile. Not so for those
    // that the nearest rotation left out until now.
    sync(position: manager.location, fresh: [], quiet: true)
    askWatches()
    return manager
  }

  /// The regions iOS can monitor for this package: the limit minus the
  /// regions of other packages of the app.
  private var available: Int {
    let others = (manager?.monitoredRegions ?? []).filter {
      $0.identifier != Rotation.boundaryId && ourId($0) == nil && watchedId($0) == nil
    }
    return max(GeofenceService.maxRegions - others.count, 0)
  }

  /// Monitors the geofences that `Rotation` chooses and stops the others.
  ///
  /// - Parameters:
  ///   - fresh: ids started again even if monitored, with their own
  ///     `initialTrigger`: geofences the app has just added.
  ///   - restored: ids started again even if monitored, without an initial
  ///     state: geofences put back after a failed add.
  ///   - asked: those of [restored] whose state is still to be asked for: the
  ///     exit if the device entered last, else the enter.
  ///   - same: ids the app has just added again with the same content:
  ///     started again only when iOS no longer has the region (it may drop
  ///     one without telling the app), or to ask for an enter that did not
  ///     come yet. An exit that came while iOS did not have it is asked for.
  ///   - quiet: whether other geofences started now get no initial state,
  ///     except for those that the nearest rotation left out until now and
  ///     that the device was not known to be in. When false (rotation), and
  ///     for those, a device already inside gets an enter event: it entered
  ///     after leaving the boundary.
  /// - Returns: the ids of [fresh] and [same] that were started.
  @discardableResult
  private func sync(
    position: CLLocation?, fresh: Set<String>, restored: Set<String> = [],
    asked: Set<String> = [], same: Set<String> = [], quiet: Bool
  ) -> Set<String> {
    guard let manager else { return [] }
    let nearest = store.rotation == Rotation.nearest
    // Where the device is now, as far as known, not where it was.
    let known = position
    let position = nearest ? position ?? lastCenter : nil
    let all = Array(store.geofences.values).sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    let held = Set(store.heldExits.filter(needsWatch))
    let (ids, boundary) = Rotation.select(
      all, available: available, position: position, mode: store.rotation, held: held)
    let chosen = Set(ids)
    if !store.unreadable {
      let stored = Set(store.geofences.keys)
      var leftOut =
        nearest
        ? store.leftOut.intersection(stored).subtracting(fresh)
          .union(
            stored.subtracting(chosen).filter { id in
              // Otherwise the device may have been inside all along.
              guard let spec = store.geofences[id] else { return false }
              return spec.reported == "exit" || spec.wantsInitialEnter
                || known.map { spec.edge($0) > 0 } ?? false
            }) : []
      // Known inside: not asked for, so nothing will come.
      if quiet {
        leftOut = leftOut.filter {
          !chosen.contains($0) || store.geofences[$0]?.reported != "enter"
        }
      }
      if leftOut != store.leftOut {
        store.leftOut = leftOut
        store.save()
      }
    }
    // Before others start: iOS refuses more regions than its limit.
    let free = available - ids.count - (boundary == nil ? 0 : 1)
    let watched = Set(held.intersection(chosen).sorted().prefix(max(free, 0)))
    if !store.unreadable {
      for id in Array(watches.keys) where !watched.contains(id) { stopWatch(id) }
    }
    if boundary == nil && hasBoundary && !store.unreadable {
      manager.stopMonitoring(for: boundaryRegion())
      hasBoundary = false
    }
    // While the file cannot be read, unknown ones are left as they are.
    for id in monitored.subtracting(chosen) where !store.unreadable || store.geofences[id] != nil {
      stop(id)
    }
    // Not monitored (for example put back after a failed add, but not
    // chosen): no exit is held back.
    let unchosen = store.heldExits.subtracting(chosen)
    if !unchosen.isEmpty {
      store.heldExits.subtract(unchosen)
      store.save()
    }
    var started: Set<String> = []
    for id in ids {
      guard let spec = store.geofences[id] else { continue }
      let isFresh = fresh.contains(id)
      let isRestored = restored.contains(id)
      let isSame = same.contains(id)
      // (Also when it was chosen before the app ended, but the answer did not
      // come any more.)
      let isLeftOut =
        store.leftOut.contains(id) && spec.reported != "enter"
        && (isRestored || !pendingInitial.contains(id))
      if !isFresh && !isRestored && !isSame && !isLeftOut && monitored.contains(id) { continue }
      // Chosen now by the nearest rotation: a device inside has entered.
      let isChosenNow =
        nearest && !isFresh && (isLeftOut || !quiet && !isRestored && !monitored.contains(id))
      if isChosenNow, !quiet, spec.reported != nil, !isChecking(id) {
        store.geofences[id]?.reported = nil
        store.save()
      }
      let isHeld = store.heldExits.contains(id)
      let initial =
        isFresh
        ? spec.wantsInitialEnter
        : isChosenNow || asked.contains(id) && spec.reported != "enter"
          || isSame
            && (pendingInitial.contains(id)
              || !isHeld && !isChecking(id)
                && (spec.wantsInitialEnter
                  // It was outside: inside now is a real entry.
                  || spec.enter && spec.reported == "exit"
                    && (store.startedAgain.contains(id) || !hasRegion(spec))))
      if initial && spec.enter {
        pendingInitial.insert(id)
      } else {
        pendingInitial.remove(id)
        // Nothing to ask for.
        if isChosenNow, store.leftOut.remove(id) != nil { store.save() }
      }
      if spec.reported == "enter", !isChosenNow, !rearming.contains(id), !isChecking(id),
        asked.contains(id)
          || (isSame || isFresh)
            && (pendingExit.contains(id) || store.startedAgain.contains(id) || !hasRegion(spec))
      {
        // Left while iOS did not have the region: it does not report that.
        // (Not asked for otherwise: iOS reports an exit only some way past the
        // border, and no enter if the device comes back before that.)
        pendingExit.insert(id)
      } else {
        pendingExit.remove(id)
      }
      if isLeftOut, !isSame, !isRestored, monitored.contains(id), hasRegion(spec) {
        // iOS has the region: only the answer is missing.
        manager.requestState(for: spec.region)
        continue
      }
      if isSame && monitored.contains(id) {
        // Asks once it has started.
        if isStarting(id) { continue }
        if hasRegion(spec) {
          // While the file cannot be read, whether they came is not known.
          if store.unreadable {
            pendingInitial.remove(id)
            pendingExit.remove(id)
            continue
          }
          // For an initial enter the region is started again: iOS counts the
          // device as inside from then on, and reports the exit.
          if !initial {
            if pendingExit.contains(id) { manager.requestState(for: spec.region) }
            continue
          }
        }
      }
      let isAsked =
        (isSame || asked.contains(id)) && (pendingInitial.contains(id) || pendingExit.contains(id))
      if isAsked || quiet && !isFresh && !isRestored && !isChosenNow {
        // Until the state is known, also when the app ends before.
        if store.startedAgain.insert(id).inserted { store.save() }
      } else {
        forgetStartedAgain(id)
      }
      let isKnown = monitored.contains(id) || quiet && !isChosenNow
      if isFresh || !isKnown || !hasRegion(spec) {
        // What comes from now on is a new transition: iOS did not tell what
        // happened while it was not monitored. (Put back after a failed add,
        // the region of that add told it until now.)
        if store.unreadable { store.geofences[id]?.isNewWhileLocked = true }
        let isTold = isRestored && monitored.contains(id)
        if !isTold, spec.enterTime > 0 || spec.exitTime > 0 {
          store.geofences[id]?.enterTime = 0
          store.geofences[id]?.exitTime = 0
          store.save()
        }
      }
      manager.startMonitoring(for: spec.region)
      monitored.insert(id)
      if isFresh || isSame { started.insert(id) }
    }
    if let boundary {
      // Replaces the previous boundary.
      manager.startMonitoring(for: boundary)
      hasBoundary = true
      boundaryCheck = true
      lastCenter = position
    }
    for id in watched.sorted() {
      guard let spec = store.geofences[id] else { continue }
      if same.contains(id), !isWatchStarting(id) {
        // Added again: not larger than needed.
        heldLast.removeValue(forKey: id)
        startWatch(spec)
      } else if watches[id] == nil {
        startWatch(spec)
      }
    }
    if nearest && boundary == nil && all.count > available && position == nil {
      // Without a position, the first geofences are monitored until one
      // comes.
      requestPosition(kCLLocationAccuracyHundredMeters, 30) { [weak self] p in
        if let p { self?.sync(position: p, fresh: [], quiet: false) }
      }
    }
    return started
  }

  private func forgetStartedAgain(_ id: String) {
    if store.startedAgain.remove(id) != nil { store.save() }
  }

  /// It is known whether the device is inside the geofence [id]. (What comes
  /// late for one that the rotation left out meanwhile does not count.)
  private func forgetUnknown(_ id: String) {
    let wasLeftOut = monitored.contains(id) && store.leftOut.remove(id) != nil
    if store.startedAgain.remove(id) != nil || wasLeftOut { store.save() }
  }

  /// Whether an add waits for the region of geofence [id] to start.
  private func isStarting(_ id: String) -> Bool {
    pendingAdds.contains { $0.waiting.contains(id) }
  }

  /// Whether the exit of geofence [id], as it is stored now, waits for a
  /// position.
  private func isChecking(_ id: String) -> Bool {
    guard let check = exitChecks[id] else { return false }
    return check.generation == store.geofences[id]?.generation
  }

  /// Whether geofence [id], which iOS says the device is outside of, was
  /// entered last. iOS calls no exit for a region that it lost and that was
  /// started again outside: it only tells the state.
  private func leftUnnoticed(_ id: String) -> Bool {
    store.geofences[id]?.reported == "enter" && !store.heldExits.contains(id) && !isChecking(id)
  }

  /// Whether the exit of geofence [id] is held back with a margin: the device
  /// may be outside already, so `GeofenceSpec.watch` is monitored too.
  private func needsWatch(_ id: String) -> Bool {
    store.heldExits.contains(id) && (store.geofences[id]?.checkMargin ?? 0) > 0
  }

  /// Whether the region of `GeofenceSpec.watch` was started a moment ago.
  private func isWatchStarting(_ id: String) -> Bool {
    guard watches[id] != nil, let last = heldLast[id] else { return false }
    return isWithin(60, of: last.time)
  }

  private func isWithin(_ seconds: TimeInterval, of time: Date?) -> Bool {
    guard let time else { return false }
    return (0..<seconds).contains(now.timeIntervalSince(time))
  }

  /// The exit of [spec] is held back now: the region of `GeofenceSpec.watch`
  /// is to be started again, reaching as far as the margin. When iOS told
  /// right after the last time that the device left it, iOS takes the device
  /// for farther away than it is, and would say so again and again: then the
  /// region grows, until the app adds the geofence again.
  private func heldBack(_ spec: GeofenceSpec) {
    guard spec.checkMargin > 0 else { return }
    let last = heldLast[spec.id]
    let first = spec.radius + spec.checkMargin
    var radius = last?.radius ?? first
    if last?.left ?? false {
      // By more each time, for a device far away that gets no position.
      radius += radius - first
      if let location = manager?.location, location.horizontalAccuracy >= 0,
        -location.timestamp.timeIntervalSinceNow < 30
      {
        radius = max(radius, spec.edge(location) + spec.radius)
      }
      radius += GeofenceService.wider
    }
    heldLast[spec.id] = (now, radius, false)
    stopWatch(spec.id)
  }

  /// Monitors the region of `GeofenceSpec.watch` and asks for its state: the
  /// device may have gone on meanwhile, which iOS does not report by itself.
  private func startWatch(_ spec: GeofenceSpec) {
    let wanted = heldLast[spec.id]?.radius ?? spec.radius + spec.checkMargin
    let limit = manager?.maximumRegionMonitoringDistance ?? 0
    let radius = limit > 0 ? min(wanted, limit) : wanted
    let region = spec.watch(radius: radius)
    stopWatch(spec.id)
    // Outside of a region smaller than wanted says nothing.
    if radius == wanted { watchAsked.insert(spec.id) }
    manager?.startMonitoring(for: region)
    watches[spec.id] = radius
    // For the answer.
    let time = BackgroundTime()
    _ = GeofenceThread.shared.after(5) { time.end() }
  }

  private func stopWatch(_ id: String) {
    watchAsked.remove(id)
    guard watches.removeValue(forKey: id) != nil else { return }
    let region = CLCircularRegion(
      center: CLLocationCoordinate2D(latitude: 0, longitude: 0), radius: 1,
      identifier: GeofenceService.watchPrefix + id)
    manager?.stopMonitoring(for: region)
  }

  /// Asks for the state of the regions of `GeofenceSpec.watch` that an earlier
  /// process started, or that were kept while the file could not be read: iOS
  /// reports an exit only once, perhaps just before that process ended.
  private func askWatches() {
    guard let manager, !store.unreadable else { return }
    store.loaded = false
    for region in manager.monitoredRegions {
      guard let id = watchedId(region), watches[id] != nil, !watchAsked.contains(id) else {
        continue
      }
      watchAsked.insert(id)
      manager.requestState(for: region)
    }
  }

  /// The file could be read at last: what is held back is known now, and what
  /// came meanwhile is handled like any other transition.
  private func loadedLate() {
    guard store.loaded, let manager else { return }
    store.loaded = false
    // Events of geofences added meanwhile.
    store.save()
    let early = store.early
    store.early = []
    let leftIt = early.contains { $0.region.identifier == Rotation.boundaryId }
    let held = store.heldExits.intersection(early.compactMap(\.id))
    // As at launch: nothing is known about what happened meanwhile. After
    // leaving the boundary, first those chosen before, so that the ones chosen
    // next are known to be new.
    sync(position: leftIt ? lastCenter : manager.location, fresh: [], quiet: true)
    if leftIt { leftBoundary() }
    // Also of those not chosen any more: what came is handled as if they were.
    store.heldExits.formUnion(held)
    askWatches()
    for crossing in early where crossing.id != nil {
      replayed = crossing
      if crossing.isEntry { didEnter(crossing.region) } else { didExit(crossing.region) }
    }
    replayed = nil
  }

  /// Keeps what iOS reported of [region] when the file could not be read so
  /// far: how to handle it is not known before. When it can be read now, all
  /// that was kept is handled, in order. Returns whether it was kept.
  private func keepEarly(_ region: CLRegion, isEntry: Bool) -> Bool {
    guard store.unreadable || !store.early.isEmpty else { return false }
    let id = ourId(region) ?? watchedId(region)
    let isBoundary = region.identifier == Rotation.boundaryId
    guard id != nil || isBoundary else { return false }
    let turned = store.early.lastIndex { $0.id == id && $0.isEntry != isEntry } ?? -1
    if let last = store.early.lastIndex(where: { $0.region.identifier == region.identifier }),
      last > turned, isWithin(GeofenceService.twice, of: store.early[last].time)
    {
      // iOS may report the same one twice in a row: the second time perhaps
      // with a better position.
      store.early[last].reportedAgain(manager?.location, at: clock())
    } else {
      if store.early.count >= GeofenceStore.maxEvents { store.early.removeFirst() }
      store.early.append(
        EarlyCrossing(
          region: region, id: id, isEntry: isEntry, time: now, location: manager?.location))
    }
    store.retryLoad()
    loadedLate()
    // Among those that the app has added since.
    if isBoundary, store.unreadable, !store.geofences.isEmpty { leftBoundary() }
    return true
  }

  /// The time and the last known position, of what is handled now.
  private var now: Date { replayed?.time ?? clock() }
  /// When iOS last told what is handled now.
  private var toldAt: Date { replayed?.lastTime ?? clock() }
  private var lastLocation: CLLocation? {
    if let replayed { return replayed.location }
    return manager?.location
  }

  /// Monitors the region of `GeofenceSpec.watch` of [spec], whose exit is held
  /// back now. When no region is free and `nearest` leaves some out anyway, the
  /// geofences are chosen again around [position], or a new one, to make room.
  private func watch(_ spec: GeofenceSpec, position: CLLocation?) {
    guard !store.unreadable else { return }
    heldBack(spec)
    let used = monitored.count + watches.count + (hasBoundary ? 1 : 0)
    if used < available {
      startWatch(spec)
    } else if store.rotation != Rotation.nearest || store.geofences.count <= available {
      return
    } else if let position {
      sync(position: position, fresh: [], quiet: false)
    } else {
      leftBoundary()
    }
  }

  /// The device left the region of `GeofenceSpec.watch` of geofence [id].
  private func leftWatch(_ id: String) {
    watchAsked.remove(id)
    guard let spec = store.geofences[id], store.heldExits.contains(id) else { return }
    if let last = heldLast[id] { heldLast[id]?.left = isWithin(GeofenceService.atOnce, of: last.time) }
    // A check that runs starts the region again if it holds the exit back.
    if isChecking(id), surelyOutside(spec) == nil { return }
    checkExit(spec)
  }

  /// Whether iOS has the region of [spec].
  private func hasRegion(_ spec: GeofenceSpec) -> Bool {
    let region = spec.region
    return manager?.monitoredRegions.contains {
      $0.identifier == region.identifier && same(region, $0)
        && $0.notifyOnEntry == region.notifyOnEntry && $0.notifyOnExit == region.notifyOnExit
    } ?? false
  }

  private func stop(_ id: String) {
    let region = CLCircularRegion(
      center: CLLocationCoordinate2D(latitude: 0, longitude: 0), radius: 1,
      identifier: GeofenceService.prefix + id)
    // Stopping goes by identifier.
    manager?.stopMonitoring(for: region)
    monitored.remove(id)
    pendingInitial.remove(id)
    pendingExit.remove(id)
    rearming.remove(id)
    forgetStartedAgain(id)
    heldLast.removeValue(forKey: id)
    stopWatch(id)
    // No longer monitored: no exit is held back any more.
    if store.heldExits.remove(id) != nil { store.save() }
  }

  private func boundaryRegion() -> CLCircularRegion {
    CLCircularRegion(
      center: CLLocationCoordinate2D(latitude: 0, longitude: 0), radius: 1,
      identifier: Rotation.boundaryId)
  }

  func launch(inBackground: Bool) {
    if store.unreadable {
      // The first unlock, or the app was suspended then and is opened now:
      // delivers what was kept back until then.
      for name in [
        UIApplication.protectedDataDidBecomeAvailableNotification,
        UIApplication.didBecomeActiveNotification,
      ] {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) {
          [weak self] _ in
          // (Posted on the main thread.)
          let isOpen = UIApplication.shared.applicationState != .background
          GeofenceThread.shared.run { self?.unlocked(isOpen: isOpen) }
        }
      }
    }
    // While the file cannot be read, there may be geofences: iOS gives the
    // event it started the app for to a manager set up now.
    if store.unreadable || !store.geofences.isEmpty || !store.events.isEmpty { ensureManager() }
    if inBackground {
      deliver()
    } else {
      _ = GeofenceThread.shared.after(3) { self.deliver() }
    }
  }

  /// The file can perhaps be read now. When the app is open, its isolate gets
  /// a few seconds to start receiving, as at launch.
  private func unlocked(isOpen: Bool) {
    waitsForApp = isOpen
    deliver()
    guard isOpen else { return }
    // Also when the user leaves the app at once.
    let time = BackgroundTime()
    _ = GeofenceThread.shared.after(3) {
      self.waitsForApp = false
      self.deliver()
      time.end()
    }
  }

  // MARK: Requests

  func capabilities(_ done: DartPort) {
    let manager = ensureManager()
    var reason: Any = NSNull()
    if !CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) {
      reason = "notSupportedByDevice"
    } else if !CLLocationManager.locationServicesEnabled() {
      // Read here, on GeofenceThread, never on the main thread.
      reason = "serviceDisabled"
    }
    let maxRadius = manager.maximumRegionMonitoringDistance
    done.result(
      .ok,
      [
        "capabilities": [
          "unavailableReason": reason,
          "maxGeofences": GeofenceService.maxGeofences,
          "systemLimit": GeofenceService.maxRegions,
          "maxRadius": maxRadius > 0 ? maxRadius : NSNull(),
          "supportsDwell": false,
          "requiresBackgroundPermission": true,
        ] as [String: Any]
      ])
  }

  func add(_ json: String, _ done: DartPort) {
    guard let items = parse(json) as? [[String: Any]] else {
      done.result(.failed, ["message": "Invalid geofences."])
      return
    }
    let specs = items.compactMap(GeofenceSpec.init)
    guard specs.count == items.count, !specs.isEmpty else {
      done.result(.failed, ["message": "Invalid geofences."])
      return
    }
    let manager = ensureManager()
    if !CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) {
      done.result(
        .unavailable,
        ["reason": "notSupportedByDevice", "message": "This device cannot monitor regions."])
      return
    }
    if !CLLocationManager.locationServicesEnabled() {
      done.result(
        .unavailable, ["reason": "serviceDisabled", "message": "Location services are off."])
      return
    }
    if manager.authorizationStatus != .authorizedAlways {
      done.result(
        .permissionMissing,
        ["missing": "always", "message": "Region monitoring needs the Always authorization."])
      return
    }
    if manager.accuracyAuthorization == .reducedAccuracy {
      done.result(
        .permissionMissing,
        ["missing": "precise", "message": "Region monitoring needs precise location."])
      return
    }
    let maxRadius = manager.maximumRegionMonitoringDistance
    if maxRadius > 0, let large = specs.first(where: { $0.radius > maxRadius }) {
      done.result(
        .failed,
        ["message": "The radius of \"\(large.id)\" is over the limit of \(maxRadius) m."])
      return
    }
    let total = Set(store.geofences.keys).union(specs.map(\.id)).count
    if total > GeofenceService.maxGeofences {
      done.result(.limit, ["limit": GeofenceService.maxGeofences])
      return
    }
    if total > available && !canRotate(available) {
      done.result(.limit, ["limit": GeofenceService.maxRegions])
      return
    }
    var added: [GeofenceSpec] = []
    store.retryLoad()
    loadedLate()
    let before = Dictionary(uniqueKeysWithValues: store.geofences.keys.map { ($0, state(of: $0)) })
    var fresh: Set<String> = []
    var same: Set<String> = []
    for var spec in specs {
      // The newest for the `newest` rotation.
      spec.order = store.nextOrder
      spec.generation = spec.order
      store.nextOrder += 1
      spec.reported = nil
      let old = store.geofences[spec.id]
      if let old, old.hasContent(of: spec) {
        // Goes on, with its exit check and an exit held back.
        spec.generation = old.generation
        spec.reported = old.reported
        spec.enterTime = old.enterTime
        spec.exitTime = old.exitTime
        spec.isEnterTold = old.isEnterTold
        spec.isNewWhileLocked = old.isNewWhileLocked
        same.insert(spec.id)
      } else if store.unreadable, old == nil, monitored.contains(spec.id), hasRegion(spec) {
        // Before the first unlock: what is stored of it is not known, but its
        // region is there. Compared once the file can be read.
        same.insert(spec.id)
      } else {
        fresh.insert(spec.id)
        // Replaced: whatever was known about being inside no longer holds.
        store.heldExits.remove(spec.id)
        heldLast.removeValue(forKey: spec.id)
        store.early.removeAll { $0.id == spec.id }
      }
      // Also before the first unlock, when `sync` stops none.
      if fresh.contains(spec.id) || spec.checkMargin <= 0 { stopWatch(spec.id) }
      store.geofences[spec.id] = spec
      added.append(spec)
    }
    store.save()
    var waiting = sync(position: manager.location, fresh: fresh, same: same, quiet: false)
    // Of an earlier add that is not done yet: this one waits for it too.
    waiting.formUnion(same.filter { monitored.contains($0) && isStarting($0) })
    let pending = PendingAdd(specs: added, before: before, waiting: waiting, done: done)
    if waiting.isEmpty {
      // Every geofence is monitored already, or far away: kept until the
      // rotation chooses it.
      done.result(.ok)
      return
    }
    pendingAdds.append(pending)
    pending.timer = GeofenceThread.shared.after(GeofenceService.timeout) { [weak self] in
      // The regions stay requested: they may still start.
      self?.finish(pending, .timeout)
    }
  }

  private func finish(_ pending: PendingAdd, _ code: ResultCode, _ fields: [String: Any] = [:]) {
    guard let index = pendingAdds.firstIndex(where: { $0 === pending }) else { return }
    pendingAdds.remove(at: index)
    pending.timer?.invalidate()
    if code != .ok && code != .timeout {
      undo(pending, later: pendingAdds[index...])
    }
    pending.done.result(code, fields)
  }

  private func state(of id: String) -> GeofenceState {
    GeofenceState(
      spec: store.geofences[id], isHeld: store.heldExits.contains(id),
      isLeftOut: store.leftOut.contains(id),
      isAsked: pendingInitial.contains(id) || pendingExit.contains(id))
  }

  /// All or none: puts back every geofence as it would be without the failed
  /// add [pending]. The same for what each [later] add, not done yet, puts
  /// back if it fails too.
  private func undo(_ pending: PendingAdd, later: ArraySlice<PendingAdd>) {
    for add in later {
      for (id, now) in add.before { add.before[id] = without(pending, id, now) }
    }
    var restored: Set<String> = []
    var asked: Set<String> = []
    for (id, now) in store.geofences {
      let old = without(pending, id, state(of: id))
      guard let spec = old.spec else {
        store.geofences.removeValue(forKey: id)
        stop(id)
        continue
      }
      store.geofences[id] = spec
      if old.isHeld { store.heldExits.insert(id) } else { store.heldExits.remove(id) }
      if old.isLeftOut { store.leftOut.insert(id) } else { store.leftOut.remove(id) }
      // With the same content, iOS has its region, unless it was stopped.
      if spec.generation != now.generation || old.isAsked && !monitored.contains(id) {
        restored.insert(id)
        if old.isAsked { asked.insert(id) }
      }
    }
    store.save()
    // No initial state for the others, since nothing changed for them.
    sync(position: manager?.location, fresh: [], restored: restored, asked: asked, quiet: true)
  }

  /// What [now], geofence [id] at some time since the add [pending] started,
  /// would be without that add. What came from iOS meanwhile holds.
  private func without(_ pending: PendingAdd, _ id: String, _ now: GeofenceState) -> GeofenceState {
    // Removed since.
    guard let new = now.spec else { return now }
    let isStored = pending.stored(new)
    let before = pending.before[id] ?? GeofenceState()
    guard let old = before.spec else { return isStored ? before : now }
    if old.generation == new.generation {
      // The same content: its place in the order may have changed, and it may
      // have been stopped to make room.
      var result = now
      if isStored { result.spec?.order = old.order }
      if !before.isLeftOut { result.isLeftOut = false }
      if !monitored.contains(id) {
        if before.isHeld, new.reported == "enter", !isChecking(id) { result.isHeld = true }
        if before.isAsked, new.reported == old.reported { result.isAsked = true }
      }
      return result
    }
    // Replaced by another add.
    guard isStored else { return now }
    var result = before
    // The same one coming again counts only if the app got it.
    result.spec?.enterTime = 0
    result.spec?.exitTime = 0
    if let reported = new.reported {
      let isEnterTold = new.enter && (new.isEnterTold || old.reported == "enter")
      // For another region, nothing is known then, unless the app got one that
      // holds for both: an enter of the inner one, or an exit of the outer one.
      let isKnown =
        same(old.region, new.region)
        || (reported == "enter"
          ? isEnterTold && isIn(new.region, old.region)
          : new.exit && isIn(old.region, new.region))
      result.spec?.reported = isKnown ? reported : nil
      if isKnown, isEnterTold { result.spec?.enterTime = new.enterTime }
      // (Not of an exit whose check ends with that add.)
      if isKnown, new.exit, reported == "exit" { result.spec?.exitTime = new.exitTime }
      if reported == "enter" { result.isLeftOut = false }
      // An exit does not answer whether the device is inside: that of another
      // region says nothing about this one.
      if reported == "enter" || old.reported == "enter" { result.isAsked = false }
    }
    if result.spec?.reported == "exit" { result.isHeld = false }
    return result
  }

  func remove(_ json: String, _ done: DartPort) {
    guard let ids = parse(json) as? [String] else {
      done.result(.failed, ["message": "Invalid ids."])
      return
    }
    let manager = ensureManager()
    for id in ids {
      store.geofences.removeValue(forKey: id)
      // Also stops a region that is not listed yet (just added).
      stop(id)
    }
    store.save()
    // The freed regions go to the next nearest geofences.
    sync(position: manager.location, fresh: [], quiet: false)
    done.result(.ok)
  }

  func removeAll(_ done: DartPort) {
    let manager = ensureManager()
    for region in manager.monitoredRegions
    where ourId(region) != nil || watchedId(region) != nil
      || region.identifier == Rotation.boundaryId
    {
      manager.stopMonitoring(for: region)
    }
    for id in monitored { stop(id) }
    for id in store.geofences.keys { stop(id) }
    for id in Array(watches.keys) { stopWatch(id) }
    manager.stopMonitoring(for: boundaryRegion())
    hasBoundary = false
    store.geofences.removeAll()
    pendingInitial.removeAll()
    pendingExit.removeAll()
    store.save()
    done.result(.ok)
  }

  /// Whether geofences beyond the limit can be rotated with [available]
  /// regions: `nearest` needs one for a geofence and one for the boundary.
  private func canRotate(_ available: Int) -> Bool {
    switch store.rotation {
    case Rotation.nearest: return available >= 2
    case Rotation.newest: return available >= 1
    default: return false
    }
  }

  func setRotation(_ mode: String, _ done: DartPort) {
    guard Rotation.modes.contains(mode) else {
      done.result(.failed, ["message": "Invalid rotation mode."])
      return
    }
    ensureManager()
    if mode == Rotation.none && store.geofences.count > available {
      done.result(.limit, ["limit": GeofenceService.maxRegions])
      return
    }
    store.rotation = mode
    store.save()
    sync(position: manager?.location, fresh: [], quiet: false)
    done.result(.ok)
  }

  func rotation(_ done: DartPort) {
    done.result(.ok, ["rotation": store.rotation])
  }

  func registered(_ done: DartPort) {
    done.result(.ok, ["geofences": store.geofences.values.map(\.json)])
  }

  func storeHandles(dispatcher: Int64, handler: Int64) {
    store.dispatcher = dispatcher
    store.handler = handler
    backgroundHandler = 0
    missingHandler = 0
    store.save()
    // No delivery here: the isolate that set the handler starts receiving
    // right after, and the events go to it.
  }

  // MARK: Delivery

  func startReceiving(_ id: Int, engine: Int, headless: Bool, port: DartPort) {
    nextOrder += 1
    receivers[id] = Receiver(id: id, engine: engine, headless: headless, port: port, order: nextOrder)
    if store.unreadable || !store.geofences.isEmpty { ensureManager() }
    deliver()
  }

  func stopReceiving(_ id: Int) {
    guard let receiver = receivers.removeValue(forKey: id) else { return }
    inflight = inflight.filter { $0.value != id }
    if receiver.headless {
      // It did not find the handler. Not started for it again: the events wait
      // for the app.
      missingHandler = backgroundHandler
      endBackground()
    }
    deliver()
  }

  func detach(engine: Int) {
    let gone = receivers.values.filter { $0.engine == engine && engine != -1 }.map(\.id)
    guard !gone.isEmpty else { return }
    for id in gone { receivers.removeValue(forKey: id) }
    inflight = inflight.filter { !gone.contains($0.value) }
    deliver()
  }

  func acknowledge(_ seq: Int) {
    inflight.removeValue(forKey: seq)
    store.events.removeAll { ($0["seq"] as? NSNumber)?.intValue == seq }
    store.save()
    if backgroundRunning && store.events.isEmpty { endBackground() }
  }

  /// Sends the events not yet sent to the preferred receiver, or starts the
  /// background isolate when there is none.
  private func deliver() {
    store.retryLoad()
    loadedLate()
    let waiting = store.events.filter {
      guard let seq = ($0["seq"] as? NSNumber)?.intValue else { return false }
      return inflight[seq] == nil
    }
    if waiting.isEmpty {
      if backgroundRunning && store.events.isEmpty { endBackground() }
      return
    }
    // An app isolate first, the most recent one.
    let target = receivers.values.max {
      ($0.headless ? 0 : 1, $0.order) < ($1.headless ? 0 : 1, $1.order)
    }
    guard let target else {
      let isMissing = missingHandler != 0 && missingHandler == store.handler
      if store.dispatcher != 0 && !isMissing && !backgroundRunning && !waitsForApp {
        beginBackground()
      }
      return
    }
    for event in waiting {
      guard let seq = (event["seq"] as? NSNumber)?.intValue else { continue }
      inflight[seq] = target.id
      target.port.send(event)
    }
  }

  private func beginBackground() {
    backgroundRunning = true
    backgroundHandler = store.handler
    let dispatcher = store.dispatcher
    backgroundTimer?.invalidate()
    backgroundTimer = GeofenceThread.shared.after(GeofenceService.backgroundLifetime) {
      [weak self] in self?.endBackground()
    }
    // The service lives as long as the app: no weak references needed.
    DispatchQueue.main.async {
      let started = WhereaboutsGeofenceBridge.startBackground?(dispatcher) ?? false
      if !started {
        GeofenceThread.shared.run { self.endBackground() }
      }
    }
  }

  private func endBackground() {
    guard backgroundRunning else { return }
    backgroundRunning = false
    backgroundTimer?.invalidate()
    backgroundTimer = nil
    let gone = receivers.values.filter(\.headless).map(\.id)
    for id in gone { receivers.removeValue(forKey: id) }
    inflight = inflight.filter { !gone.contains($0.value) }
    DispatchQueue.main.async { WhereaboutsGeofenceBridge.stopBackground?() }
  }

  /// Keeps an event and delivers it. [location] is the position that
  /// confirmed it; by default the last position Core Location knows. [time]
  /// is when it came, if a check that has ended since confirmed it, and [told]
  /// when iOS told it last, if not now.
  private func record(
    _ id: String, _ transition: String, location: CLLocation? = nil, time: Date? = nil,
    told: Date? = nil
  ) {
    var event: [String: Any] = [
      "seq": store.takeSeq(), "id": id, "transition": transition,
      "timestamp": ((time ?? now).timeIntervalSince1970 * 1000).rounded(),
    ]
    if let location = location ?? lastLocation, location.horizontalAccuracy >= 0,
      CLLocationCoordinate2DIsValid(location.coordinate)
    {
      event["location"] = [
        "latitude": location.coordinate.latitude, "longitude": location.coordinate.longitude,
        "accuracy": location.horizontalAccuracy,
        "timestamp": (location.timestamp.timeIntervalSince1970 * 1000).rounded(),
      ]
    }
    store.events.append(event)
    store.geofences[id]?.reported = transition
    var wasWatched = false
    if transition == "enter" {
      store.geofences[id]?.enterTime = toldAt.timeIntervalSince1970
      store.geofences[id]?.exitTime = 0
      store.geofences[id]?.isEnterTold = true
    } else {
      wasWatched = needsWatch(id)
      // (With a margin, iOS may report the exit of the other region too.)
      store.geofences[id]?.exitTime = (told ?? toldAt).timeIntervalSince1970
      store.geofences[id]?.isEnterTold = false
      store.heldExits.remove(id)
      heldLast.removeValue(forKey: id)
    }
    store.save()
    if wasWatched { stopWatch(id) }
    deliver()
  }

  // MARK: Boundary and exit checks

  /// The device left the boundary: chooses the geofences again around its
  /// new position.
  private func leftBoundary() {
    let time = BackgroundTime()
    requestPosition(kCLLocationAccuracyHundredMeters, 15) { [weak self] p in
      guard let self else { return }
      self.sync(position: p ?? self.manager?.location, fresh: [], quiet: false)
      time.end()
    }
  }

  /// Checks the exit of [spec] with its exit check before reporting it:
  /// reported when a recent position is farther outside than its accuracy
  /// plus the margin, or a new precise one is past the margin, or no position
  /// comes and `reportIfUnknown` is set. Otherwise the exit is held back: the
  /// device counts as inside, and the region is started again so that iOS
  /// reports the next transition (an exit, checked again, or an enter, not
  /// reported). With a margin, `GeofenceSpec.watch` is monitored too.
  private func checkExit(_ spec: GeofenceSpec) {
    let early = isChecking(spec.id) ? exitChecks[spec.id]?.early : nil
    if let last = surelyOutside(spec) {
      exitChecks.removeValue(forKey: spec.id)
      record(spec.id, "exit", location: last, time: early?.time)
      return
    }
    lastCheck += 1
    let number = lastCheck
    exitChecks[spec.id] = (number, spec.generation, early ?? replayed, toldAt)
    let time = BackgroundTime()
    requestPosition(kCLLocationAccuracyBest, spec.checkTimeout) {
      [weak self] fix in
      guard let self else { return }
      guard let check = self.exitChecks[spec.id], check.number == number else {
        time.end()
        return
      }
      self.exitChecks.removeValue(forKey: spec.id)
      // Removed or replaced meanwhile.
      if let current = self.store.geofences[spec.id], current.generation == spec.generation,
        current.exit
      {
        let usable = fix.flatMap { $0.horizontalAccuracy >= 0 ? $0 : nil }
        let outside = usable.map { current.edge($0) > current.checkMargin } ?? current.reportIfUnknown
        if outside {
          self.record(
            spec.id, "exit", location: usable ?? check.early?.location, time: check.early?.time,
            told: check.told)
        } else if self.monitored.contains(spec.id), current.reported != "exit" {
          // Otherwise no longer monitored, or the app was told last that the
          // device is outside: nothing to hold back.
          self.store.heldExits.insert(spec.id)
          self.store.geofences[spec.id]?.reported = "enter"
          self.store.save()
          self.pendingInitial.remove(spec.id)
          self.pendingExit.remove(spec.id)
          self.rearming.insert(spec.id)
          self.manager?.stopMonitoring(for: current.region)
          self.manager?.startMonitoring(for: current.region)
          if current.checkMargin > 0 {
            self.watch(current, position: usable)
          }
        }
      }
      time.end()
    }
  }

  /// Whether the position kept with [early], an exit, was recent and surely
  /// not past the margin of [spec].
  private func wasInside(_ early: EarlyCrossing, _ spec: GeofenceSpec) -> Bool {
    guard let last = early.location, last.horizontalAccuracy >= 0,
      early.time.timeIntervalSince(last.timestamp) < 30
    else { return false }
    return spec.edge(last) + last.horizontalAccuracy <= spec.checkMargin
  }

  /// The last known position, if it is recent and farther outside [spec] than
  /// its accuracy plus the margin.
  private func surelyOutside(_ spec: GeofenceSpec) -> CLLocation? {
    guard let last = replayed?.outermost ?? lastLocation, last.horizontalAccuracy >= 0,
      now.timeIntervalSince(last.timestamp) < 30,
      spec.edge(last) - last.horizontalAccuracy > spec.checkMargin
    else { return nil }
    return last
  }

  // MARK: CLLocationManagerDelegate

  private func ourId(_ region: CLRegion?) -> String? {
    guard let identifier = region?.identifier, identifier.hasPrefix(GeofenceService.prefix)
    else { return nil }
    return String(identifier.dropFirst(GeofenceService.prefix.count))
  }

  /// The id of the geofence whose `GeofenceSpec.watch` is [region].
  private func watchedId(_ region: CLRegion?) -> String? {
    guard let identifier = region?.identifier, identifier.hasPrefix(GeofenceService.watchPrefix)
    else { return nil }
    return String(identifier.dropFirst(GeofenceService.watchPrefix.count))
  }

  /// Whether [region] is one of this package's geofences and reports the
  /// transition.
  private func reports(_ region: CLRegion, enter: Bool) -> String? {
    guard let id = ourId(region), let spec = store.geofences[id] else { return nil }
    return (enter ? spec.enter : spec.exit) ? id : nil
  }

  func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
    if !keepEarly(region, isEntry: true) { didEnter(region) }
  }

  private func didEnter(_ region: CLRegion) {
    entered(region)
    if let id = ourId(region), !store.unreadable, !needsWatch(id) {
      // Back inside: no exit is held back any more.
      heldLast.removeValue(forKey: id)
      stopWatch(id)
    }
  }

  /// The device entered [region], a geofence.
  private func entered(_ region: CLRegion) {
    let wasLost = ourId(region).map { store.startedAgain.contains($0) } ?? false
    if let id = ourId(region) {
      pendingExit.remove(id)
      forgetUnknown(id)
    }
    if let id = ourId(region), isChecking(id) {
      // Back inside before the exit check was done: neither is reported,
      // unless the app was told last that the device is outside.
      let early = exitChecks.removeValue(forKey: id)?.early
      if let early, let spec = store.geofences[id], spec.reportIfUnknown,
        now.timeIntervalSince(early.time) > spec.checkTimeout, !wasInside(early, spec)
      {
        // Out for longer than a check takes, before the first unlock.
        let current = replayed
        replayed = early
        record(id, "exit")
        replayed = current
      } else if store.geofences[id]?.reported != "exit" {
        setLast(region, "enter")
        // Both the state and an event may tell it.
        pendingInitial.remove(id)
        return
      }
    }
    guard let id = reports(region, enter: true) else {
      // Watched only to know that the device is inside.
      setLast(region, "enter")
      return
    }
    pendingInitial.remove(id)
    // Back inside after an exit that was held back: not reported.
    if store.heldExits.remove(id) != nil {
      setLast(region, "enter")
      return
    }
    if let spec = store.geofences[id], spec.reported == "enter" {
      // The same one again.
      if isAgain(spec.enterTime) { return }
      // Inside as before: iOS lost the region, and it was started again.
      if wasLost {
        setLast(region, "enter")
        return
      }
    }
    record(id, "enter")
  }

  func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    if !keepEarly(region, isEntry: false) { didExit(region) }
  }

  private func didExit(_ region: CLRegion) {
    if region.identifier == Rotation.boundaryId {
      boundaryCheck = false
      leftBoundary()
      return
    }
    if let id = watchedId(region) {
      leftWatch(id)
      return
    }
    // The same one again.
    if let id = ourId(region), let spec = store.geofences[id],
      spec.reported == "exit" || isChecking(id), isAgain(spec.exitTime)
    {
      if isChecking(id), let location = surelyOutside(spec) {
        // Settles the check that runs, which may get no position.
        let early = exitChecks.removeValue(forKey: id)?.early
        record(id, "exit", location: location, time: early?.time)
      }
      return
    }
    left(region)
  }

  /// Whether a transition that comes now is the one that came at [time],
  /// when none came in between.
  private func isAgain(_ time: TimeInterval) -> Bool {
    let since = now.timeIntervalSince1970 - time
    // A state may have told it before one that waited for the first unlock.
    return (0..<GeofenceService.twice).contains(replayed == nil ? since : abs(since))
  }

  /// Stores a transition that is not reported to the app.
  private func setLast(_ region: CLRegion, _ transition: String) {
    guard let id = ourId(region), store.geofences[id] != nil else { return }
    store.geofences[id]?.reported = transition
    if transition == "enter" {
      store.geofences[id]?.enterTime = toldAt.timeIntervalSince1970
      store.geofences[id]?.exitTime = 0
    }
    // The exit held back is over: outside, or inside again.
    store.heldExits.remove(id)
    store.save()
  }

  /// The device left [region], a geofence.
  private func left(_ region: CLRegion) {
    if let id = ourId(region) {
      pendingExit.remove(id)
      forgetUnknown(id)
    }
    guard let id = reports(region, enter: false) else {
      // Watched only to know that the device is outside.
      setLast(region, "exit")
      return
    }
    pendingInitial.remove(id)
    // (With a margin, the exit stays held back until it is reported, also when
    // the app ends during the check.)
    if !needsWatch(id), store.heldExits.remove(id) != nil { store.save() }
    if let spec = store.geofences[id], spec.checkExit {
      checkExit(spec)
    } else {
      record(id, "exit")
    }
  }

  func locationManager(_ manager: CLLocationManager, didStartMonitoringFor region: CLRegion) {
    if region.identifier == Rotation.boundaryId {
      if boundaryCheck { manager.requestState(for: region) }
      return
    }
    if let id = watchedId(region) {
      if watchAsked.contains(id) { manager.requestState(for: region) }
      return
    }
    guard let id = ourId(region) else { return }
    rearming.remove(id)
    if pendingInitial.contains(id) || pendingExit.contains(id) {
      manager.requestState(for: region)
    }
    started(id, region)
  }

  func locationManager(
    _ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion
  ) {
    if region.identifier == Rotation.boundaryId {
      guard boundaryCheck, state != .unknown else { return }
      boundaryCheck = false
      if state == .outside { leftBoundary() }
      return
    }
    if let id = watchedId(region) {
      guard state != .unknown, watchAsked.remove(id) != nil else { return }
      if state == .outside { leftWatch(id) }
      return
    }
    // Also called on every transition: only the first known state after the
    // start counts here. The state right after the start is often unknown;
    // the known one follows.
    guard let id = ourId(region), state != .unknown else { return }
    let wantsEnter = pendingInitial.remove(id) != nil
    let wantsExit = pendingExit.remove(id) != nil
    if wantsEnter || wantsExit { forgetUnknown(id) }
    if state == .inside, wantsEnter, store.geofences[id]?.enter == true {
      if isChecking(id) {
        // Chosen again while its exit is checked: like an enter then.
        didEnter(region)
      } else {
        record(id, "enter")
      }
    } else if state == .outside, wantsExit || !store.unreadable && leftUnnoticed(id) {
      // Also while its check runs: the event for it may follow.
      store.geofences[id]?.exitTime = now.timeIntervalSince1970
      left(region)
    }
  }

  func locationManager(
    _ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error
  ) {
    let code = (error as? CLError)?.code
    // Delays are not failures: the region is monitored, events may come late.
    if code == .regionMonitoringSetupDelayed || code == .regionMonitoringResponseDelayed {
      if let region, let id = ourId(region) { started(id, region) }
      return
    }
    if region?.identifier == Rotation.boundaryId {
      // Without a boundary the rotation waits for the next request or launch.
      hasBoundary = false
      return
    }
    if let id = watchedId(region) {
      // Started again with the next change, event or launch.
      stopWatch(id)
      return
    }
    guard let id = ourId(region) else { return }
    let failure: (ResultCode, [String: Any]) =
      code == .regionMonitoringDenied
      ? (.permissionMissing, ["missing": "always", "message": "Region monitoring was denied."])
      : (.failed, ["message": "Monitoring \"\(id)\" failed: \(error)"])
    let pending = pendingAdd(for: id, region, failure: failure)
    if let pending, !pending.stored(store.geofences[id]) {
      // The region of an add replaced since: the stored one may still start.
      finish(pending, failure.0, failure.1)
      return
    }
    if pending == nil, let stored = store.geofences[id], !same(stored.region, region) {
      // A region replaced since failed late.
      return
    }
    pendingInitial.remove(id)
    pendingExit.remove(id)
    rearming.remove(id)
    monitored.remove(id)
    if let pending {
      finish(pending, failure.0, failure.1)
    } else if store.geofences[id] != nil {
      // Failed later, for example after a timeout: no longer registered.
      stop(id)
      store.geofences.removeValue(forKey: id)
      store.save()
    }
  }

  private func started(_ id: String, _ region: CLRegion) {
    guard let pending = pendingAdd(for: id, region) else { return }
    pending.waiting.remove(id)
    if pending.waiting.isEmpty { finish(pending, .ok) }
  }

  /// The pending add that a start or failure of [region], geofence [id], is
  /// for: one whose geofence has the region's center and radius (none for
  /// the region of an add already done, or of a geofence put back). When
  /// that is so for more than one, it counts for the add whose geofence is
  /// the stored one, and earlier adds that waited for it no longer do: a
  /// later add replaced it. With a [failure] (the region did not start),
  /// they fail with it: which of them it was for is not known.
  private func pendingAdd(
    for id: String, _ region: CLRegion?, failure: (ResultCode, [String: Any])? = nil
  ) -> PendingAdd? {
    let waiting = pendingAdds.filter { $0.waiting.contains(id) }
    let owner = waiting.last { $0.stored(store.geofences[id]) }
    let matching = waiting.filter { pending in
      pending.specs.last { $0.id == id }.map { same($0.region, region) } ?? false
    }
    if let earlier = matching.last, owner == nil || !matching.contains(where: { $0 === owner }) {
      // The region of an earlier add: only that add is answered.
      return earlier
    }
    if matching.isEmpty, region is CLCircularRegion {
      // Of none of the waiting adds: of an add already done, or a geofence
      // put back.
      return nil
    }
    for other in waiting where other !== owner {
      other.waiting.remove(id)
      if let failure {
        finish(other, failure.0, failure.1)
      } else if other.waiting.isEmpty {
        finish(other, .ok)
      }
    }
    return owner
  }

  /// Whether [region] has the center and radius of [circle], within about a
  /// meter. A radius over the limit counts as the limit, which iOS may use
  /// instead.
  private func same(_ circle: CLCircularRegion, _ region: CLRegion?) -> Bool {
    guard let region = region as? CLCircularRegion else { return false }
    let limit = manager?.maximumRegionMonitoringDistance ?? 0
    let radius = limit > 0 ? min(circle.radius, limit) : circle.radius
    return abs(circle.center.latitude - region.center.latitude) < 1e-5
      && abs(circle.center.longitude - region.center.longitude) < 1e-5
      && (abs(radius - region.radius) < 0.5 || abs(circle.radius - region.radius) < 0.5)
  }

  /// Whether [inner] lies in [outer], as iOS monitors them.
  private func isIn(_ inner: CLCircularRegion, _ outer: CLCircularRegion) -> Bool {
    let limit = manager?.maximumRegionMonitoringDistance ?? 0
    func radius(_ region: CLCircularRegion) -> Double {
      limit > 0 ? min(region.radius, limit) : region.radius
    }
    let distance = CLLocation(latitude: inner.center.latitude, longitude: inner.center.longitude)
      .distance(
        from: CLLocation(latitude: outer.center.latitude, longitude: outer.center.longitude))
    return distance + radius(inner) <= radius(outer)
  }

  private func parse(_ json: String) -> Any? {
    try? JSONSerialization.jsonObject(with: Data(json.utf8))
  }
}
