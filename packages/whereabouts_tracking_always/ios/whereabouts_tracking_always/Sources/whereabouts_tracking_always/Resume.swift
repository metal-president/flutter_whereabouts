import CoreLocation
import Foundation

/// What is kept on the device for the tracking after the app has ended: the
/// settings of a running session (nil when none runs) and the Dart
/// callback handles. A JSON file in Application Support. Used on
/// `BackgroundThread` only.
///
/// The file cannot be read before the first unlock after a restart of the
/// device, when iOS may start the app already. Until it can be, it is not
/// written over, and what is set meanwhile is kept in memory; then both are
/// merged and the tracking goes on (`readAgain`).
final class Store {
  static let shared = Store()

  private struct Contents: Codable {
    var active: TrackingConfig?
    var dispatcher: Int64 = 0
    var handler: Int64 = 0
    /// Why the tracking last ended, and when (milliseconds).
    var lastEnd: String?
    var lastEndTime: Double?
  }

  private var contents = Contents()
  private let url: URL?

  /// Whether the file is there but could not be read yet.
  private var unreadable = false
  /// What was set while the file could not be read, and so replaces what is
  /// in it: the callback handles, and the settings with the last end.
  private var handlesSet = false
  private var activeSet = false
  /// When the tracking was stopped while the file could not be read
  /// (milliseconds). Also kept in a file of its own, so that the tracking
  /// does not go on if the app ends before then.
  private var stopTime: Double?
  private let stopURL: URL?
  private var retryTimer: Timer?

  private init() {
    let directory = FileManager.default
      .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("whereabouts_tracking_always", isDirectory: true)
    url = directory?.appendingPathComponent("state.json")
    stopURL = directory?.appendingPathComponent("stopped")
    if let stopURL, let text = try? String(contentsOf: stopURL, encoding: .utf8) {
      stopTime = Double(text) ?? Self.now
    }
    load()
    if unreadable { startRetrying() }
  }

  /// Reads the file, unless it cannot be read yet, and merges what was set
  /// meanwhile.
  private func load() {
    var stored = Contents()
    if let url, FileManager.default.fileExists(atPath: url.path) {
      guard let data = try? Data(contentsOf: url) else {
        unreadable = true
        return
      }
      // A damaged file counts as empty.
      if let decoded = try? JSONDecoder().decode(Contents.self, from: data) { stored = decoded }
    }
    unreadable = false
    if handlesSet {
      stored.dispatcher = contents.dispatcher
      stored.handler = contents.handler
    }
    if activeSet {
      stored.active = contents.active
      stored.lastEnd = contents.lastEnd
      stored.lastEndTime = contents.lastEndTime
    } else if let stopTime, stored.active != nil {
      stored.active = nil
      stored.lastEnd = "stopped"
      stored.lastEndTime = stopTime
    }
    contents = stored
    if handlesSet || activeSet || stopTime != nil { save() }
  }

  /// Reads the file if it could not be read so far. Once it can be, the
  /// tracking after the app has ended goes on as at a launch, unless it was
  /// stopped, a session runs, or [resume] is false: it is about to be stopped.
  func readAgain(resume: Bool = true) {
    guard unreadable else { return }
    load()
    guard !unreadable else { return }
    retryTimer?.invalidate()
    retryTimer = nil
    if resume { Sessions.shared.launch() }
  }

  private func setStopTime(_ time: Double?) {
    guard time != stopTime else { return }
    stopTime = time
    guard let stopURL else { return }
    if let time {
      try? FileManager.default.createDirectory(
        at: stopURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      // Not protected, so that it can be written and read before the first
      // unlock.
      try? Data(String(time).utf8).write(to: stopURL, options: [.atomic, .noFileProtection])
    } else {
      try? FileManager.default.removeItem(at: stopURL)
    }
  }

  /// Tries every two seconds while the app runs, which iOS may allow for only
  /// a few seconds at a time in the background. Nothing tells a suspended app
  /// about the unlock.
  private func startRetrying() {
    let timer = Timer(timeInterval: 2, repeats: true) { _ in Store.shared.readAgain() }
    RunLoop.current.add(timer, forMode: .default)
    retryTimer = timer
  }

  var active: TrackingConfig? { contents.active }
  var dispatcher: Int64 { contents.dispatcher }
  var handler: Int64 { contents.handler }

  func setActive(_ config: TrackingConfig?) {
    // No tracking after the app has ended: no region to start the app again.
    if config == nil { ResumeRegion.remove() }
    if unreadable {
      activeSet = true
      setStopTime(config == nil ? Self.now : nil)
    }
    guard contents.active != config else { return }
    contents.active = config
    // A new watch: the previous end is no longer news.
    if config != nil { contents.lastEnd = nil }
    save()
  }

  /// Why and when the tracking last ended, as JSON, or nil.
  var lastEndJSON: String? {
    guard let reason = contents.lastEnd, let time = contents.lastEndTime else { return nil }
    let object: [String: Any] = ["reason": reason, "time": time]
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  /// Records that the tracking ended for [reason] (`stopped`,
  /// `permissionMissing`, `failed`) and stops the tracking after the app has
  /// ended.
  func recordEnd(_ reason: String) {
    if unreadable {
      activeSet = true
      setStopTime(Self.now)
    }
    contents.lastEnd = reason
    contents.lastEndTime = Self.now
    contents.active = nil
    ResumeRegion.remove()
    save()
  }

  /// Records that the tracking was stopped, if it was set up.
  func recordStop() {
    if contents.active != nil {
      recordEnd("stopped")
    } else if unreadable && !activeSet {
      // Known once the file can be read.
      setStopTime(Self.now)
      ResumeRegion.remove()
    } else {
      return
    }
    // Also those that an earlier process started, when nothing runs in this
    // one that ends them.
    CLLocationManager().stopMonitoringSignificantLocationChanges()
  }

  private static var now: Double { (Date().timeIntervalSince1970 * 1000).rounded() }

  func setHandles(dispatcher: Int64, handler: Int64) {
    if unreadable { handlesSet = true }
    contents.dispatcher = dispatcher
    contents.handler = handler
    save()
  }

  private func save() {
    // Not before the file has been read: `load` writes it then.
    guard !unreadable, let url, let data = try? JSONEncoder().encode(contents) else { return }
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Readable after the first unlock, also when iOS starts the app in the
    // background with the device locked.
    do {
      try data.write(
        to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      // In the file now, also what came after it.
      setStopTime(nil)
    } catch {}
  }
}

/// The tracking after the app has ended: location updates with the stored
/// settings, whose positions go to `Delivery`, and significant location
/// changes, for which iOS starts the app again. Used on `BackgroundThread`
/// only.
final class Tracker: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private let config: TrackingConfig
  private var paused = false
  private var activitySession: AnyObject?
  private var serviceSession: AnyObject?
  private var servicesEnabled = true
  /// Called when the permission is gone: the tracking cannot go on.
  private let onPermissionLost: () -> Void
  /// Checks the permission again a second after it read as missing.
  private var permissionCheck: Timer?

  init(config: TrackingConfig, onPermissionLost: @escaping () -> Void) {
    self.config = config
    self.onPermissionLost = onPermissionLost
  }

  func start() {
    manager.desiredAccuracy = desiredAccuracy(config.accuracy)
    manager.distanceFilter =
      config.distanceFilter > 0 ? config.distanceFilter : kCLDistanceFilterNone
    manager.activityType = clActivityType(config.activityType)
    manager.pausesLocationUpdatesAutomatically = config.pausesAutomatically
    manager.allowsBackgroundLocationUpdates = true
    manager.showsBackgroundLocationIndicator = config.showsIndicator
    servicesEnabled = CLLocationManager.locationServicesEnabled()
    manager.delegate = self
    manager.startUpdatingLocation()
    manager.startMonitoringSignificantLocationChanges()
    if #available(iOS 17.0, *) {
      activitySession = CLBackgroundActivitySession()
    }
    serviceSession = startService(serviceSession, manager.authorizationStatus)
  }

  func stop() {
    permissionCheck?.invalidate()
    permissionCheck = nil
    manager.delegate = nil
    manager.stopUpdatingLocation()
    manager.stopMonitoringSignificantLocationChanges()
    manager.allowsBackgroundLocationUpdates = false
    endSessions(activitySession, serviceSession)
    activitySession = nil
    serviceSession = nil
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    if paused {
      // A significant change after an automatic pause: start again.
      paused = false
      manager.startUpdatingLocation()
    }
    let filter = config.filterFields
    for location in locations
    where location.horizontalAccuracy >= 0 && CLLocationCoordinate2DIsValid(location.coordinate) {
      guard var fields = encode(location) else { continue }
      // Applied in Dart before the handler, which measures the age from the
      // time the position arrived, however long it waits.
      if let filter {
        fields["filter"] = filter
        fields["received"] = (Date().timeIntervalSince1970 * 1000).rounded()
      }
      Delivery.shared.enqueue(fields)
    }
    if let last = locations.last { ResumeRegion.update(manager, around: last) }
  }

  func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
    paused = true
  }

  func locationManagerDidResumeLocationUpdates(_ manager: CLLocationManager) {
    paused = false
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    // Called when the permission or the location services setting changes.
    let enabled = CLLocationManager.locationServicesEnabled()
    if enabled != servicesEnabled {
      servicesEnabled = enabled
      Delivery.shared.enqueue(["type": enabled ? "serviceEnabled" : "serviceDisabled"])
    }
    // With location services off, the authorization reads as missing too.
    // Right after they are turned on it may also, for a moment: checked
    // again a second later, as for a watch.
    if permissionMissing {
      checkPermission()
      return
    }
    serviceSession = startService(serviceSession, manager.authorizationStatus)
  }

  private func checkPermission() {
    guard permissionCheck == nil else { return }
    let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
      guard let self else { return }
      self.permissionCheck = nil
      if self.permissionMissing {
        self.onPermissionLost()
      } else {
        self.serviceSession = startService(self.serviceSession, self.manager.authorizationStatus)
      }
    }
    RunLoop.current.add(timer, forMode: .default)
    permissionCheck = timer
  }

  private var permissionMissing: Bool {
    CLLocationManager.locationServicesEnabled() && manager.authorizationStatus != .authorizedAlways
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    // Updates go on; a revoked permission comes through the authorization.
  }
}

/// A location as the fields of a Dart event (see `decodeEvent`), or nil if
/// its coordinates, accuracy or time are not finite numbers. Other values
/// that are not are left out, as JSON has no such numbers.
func encode(_ location: CLLocation) -> [String: Any]? {
  var event: [String: Any] = [
    "lat": location.coordinate.latitude,
    "lng": location.coordinate.longitude,
    "acc": location.horizontalAccuracy,
    "time": (location.timestamp.timeIntervalSince1970 * 1000).rounded(),
  ]
  guard event.values.allSatisfy({ ($0 as? Double)?.isFinite ?? false }) else { return nil }
  func put(_ name: String, _ value: Double) {
    if value.isFinite { event[name] = value }
  }
  if location.verticalAccuracy >= 0 {
    put("alt", location.ellipsoidalAltitude)
    put("altAcc", location.verticalAccuracy)
    put("msl", location.altitude)
    put("mslAcc", location.verticalAccuracy)
  }
  if location.speed >= 0 { put("speed", location.speed) }
  if location.speedAccuracy >= 0 { put("speedAcc", location.speedAccuracy) }
  if location.course >= 0 { put("heading", location.course) }
  if location.courseAccuracy >= 0 { put("headingAcc", location.courseAccuracy) }
  if let info = location.sourceInformation {
    event["mock"] = info.isSimulatedBySoftware
    event["accessory"] = info.isProducedByAccessory
  }
  if let floor = location.floor { event["floor"] = floor.level }
  return event
}

/// Sends the positions of the tracking after the app has ended to a Dart
/// receiver: an app isolate with a handler if there is one, else the
/// background isolate, which is started for them. Positions wait until
/// acknowledged (at most `limit`, the oldest are dropped first): in memory,
/// and with `persist` also in a file, so that they reach the handler after
/// the app has ended again. Used on `BackgroundThread` only.
final class Delivery {
  static let shared = Delivery()

  static let limit = 1000

  private struct Receiver {
    let id: Int
    let engine: Int
    let headless: Bool
    let port: EventPort
  }

  private struct Event {
    let seq: Int64
    /// The position without its seq, as kept in the file, with `attempts`
    /// once the handler has failed for it.
    private(set) var fields: [String: Any]
    /// Whether it was read from the device, or came while `persist` was set:
    /// it stays on the device until handled, whatever `persist` says now.
    let kept: Bool
    /// What a receiver gets: `fields` with the seq.
    private(set) var json = ""

    init?(seq: Int64, fields: [String: Any], kept: Bool) {
      self.seq = seq
      self.fields = fields
      self.kept = kept
      guard let json = encoded() else { return nil }
      self.json = json
    }

    mutating func setAttempts(_ attempts: Int) {
      fields["attempts"] = attempts
      if let json = encoded() { self.json = json }
    }

    /// With `attempts` if the event is kept: Dart tries those again.
    private func encoded() -> String? {
      var event = fields
      event["seq"] = seq
      event["attempts"] = kept ? fields["attempts"] as? Int ?? 0 : nil
      // JSONSerialization raises an Objective-C exception (which Swift cannot
      // catch) for values it cannot encode, so check first.
      guard JSONSerialization.isValidJSONObject(event),
        let data = try? JSONSerialization.data(withJSONObject: event)
      else { return nil }
      return String(data: data, encoding: .utf8)
    }
  }

  private var queue: [Event] = []
  private var nextSeq: Int64 = 1
  private var receivers: [Receiver] = []
  /// The receiver the queued events were sent to.
  private var current: Int?
  private var engineStarted = false
  private var tracking = false
  private var loaded = false
  private var saveScheduled = false
  /// The events sent to the current receiver and not acknowledged yet; the
  /// receiver acknowledges each one, also those it drops (or it goes away).
  private var inFlight = Set<Int64>()
  /// The stored handler that the background isolate did not find: the isolate
  /// is not started for it again in this process.
  private var missingHandler: Int64 = 0

  /// Whether waiting positions are kept on the device (`PendingBuffer.storage`).
  var persist = false

  /// The file of the waiting positions: excluded from backups, readable after
  /// the first unlock.
  private lazy var file: URL? = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
    .appendingPathComponent("whereabouts_tracking_always", isDirectory: true)
    .appendingPathComponent("pending.json")

  /// Writes the file away from `BackgroundThread`.
  private let writer = DispatchQueue(label: "whereabouts_tracking_always.pending")

  func enqueue(_ fields: [String: Any]) {
    tracking = true
    if let event = event(fields, kept: persist) { queue.append(event) }
    trim()
    scheduleSave()
    flush()
  }

  private func event(_ fields: [String: Any], kept: Bool) -> Event? {
    defer { nextSeq += 1 }
    return Event(seq: nextSeq, fields: fields, kept: kept)
  }

  private func trim() {
    if queue.count > Self.limit {
      // The oldest go; one sent and not acknowledged yet is not waited for.
      for old in queue.prefix(queue.count - Self.limit) { inFlight.remove(old.seq) }
      queue.removeFirst(queue.count - Self.limit)
    }
  }

  /// Queues the positions kept on the device, once per process. They go to a
  /// receiver if one is there, else once one is or the tracking sends the
  /// next position; a launch does not start the background isolate by itself,
  /// so that the app isolate can take them. A file that cannot be read yet
  /// (before the first unlock) is left alone and read again later; one whose
  /// content is broken never can be, and is removed.
  func loadPending() {
    guard !loaded, let file else { return }
    // Left by a process that ended while it wrote.
    writer.async { try? FileManager.default.removeItem(at: Self.temp(file)) }
    guard FileManager.default.fileExists(atPath: file.path) else {
      loaded = true
      return
    }
    guard let data = try? Data(contentsOf: file) else { return }
    loaded = true
    guard let saved = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
      writer.async { Self.remove(file) }
      return
    }
    // Before those that came until the file could be read, which are newer.
    queue.insert(contentsOf: saved.compactMap { event($0, kept: true) }, at: 0)
    trim()
    if !receivers.isEmpty { flush() }
  }

  /// Forgets the waiting positions, also those on the device.
  func clear() {
    // The receiver does not try the events it has again; it acknowledges them
    // still.
    if !inFlight.isEmpty, let receiver = receivers.first(where: { $0.id == current }) {
      receiver.port.send(#"{"type":"stopped","seq":\#(nextSeq - 1)}"#)
    }
    queue.removeAll()
    loaded = true
    if let file { writer.async { Self.remove(file) } }
    // A handler that is still handling an event (it may have called stop
    // itself) keeps the background isolate until it is done.
    stopEngineIfDone()
  }

  /// Saves the waiting positions within a second, at most once a second.
  private func scheduleSave() {
    guard !saveScheduled else { return }
    saveScheduled = true
    DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
      BackgroundThread.shared.run {
        Delivery.shared.saveScheduled = false
        Delivery.shared.save()
      }
    }
  }

  private func save() {
    guard let file else { return }
    // Never written over before it was read: it may hold positions still.
    if !loaded { loadPending() }
    guard loaded else { return }
    let saved = queue.filter { persist || $0.kept }.map { $0.fields }
    guard !saved.isEmpty else {
      // Nothing to keep, or not asked to: no file.
      writer.async { Self.remove(file) }
      return
    }
    guard let data = try? JSONSerialization.data(withJSONObject: saved) else { return }
    writer.async { Self.write(data, to: file) }
  }

  /// The file that `write` writes before it takes the place of [file]. Not
  /// that of an atomic write: its name is not known, so it could not be
  /// removed after the process ended while it wrote.
  private static func temp(_ file: URL) -> URL {
    file.appendingPathExtension("tmp")
  }

  private static func remove(_ file: URL) {
    try? FileManager.default.removeItem(at: file)
    try? FileManager.default.removeItem(at: temp(file))
  }

  private static func write(_ data: Data, to file: URL) {
    var temp = temp(file)
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: temp, options: .completeFileProtectionUntilFirstUserAuthentication)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? temp.setResourceValues(values)
      // Replaces the file in one step.
      if rename(temp.path, file.path) == 0 { return }
    } catch {}
    try? FileManager.default.removeItem(at: temp)
  }

  func addReceiver(_ id: Int, engine: Int, headless: Bool, port: EventPort) {
    // The background isolate was stopped before its registration came: its
    // engine is gone.
    if headless && !engineStarted { return }
    receivers.removeAll { $0.id == id }
    if current == id { receiverGone() }
    receivers.append(Receiver(id: id, engine: engine, headless: headless, port: port))
    flush()
    stopEngineIfDone()
  }

  func removeReceiver(_ id: Int) {
    receivers.removeAll { $0.id == id }
    if current == id { receiverGone() }
    flush()
    stopEngineIfDone()
  }

  func removeReceivers(engine: Int) {
    receivers.removeAll { $0.engine == engine }
    if let current, !receivers.contains(where: { $0.id == current }) { receiverGone() }
    flush()
    stopEngineIfDone()
  }

  /// The current receiver is gone: its events go to the next one.
  private func receiverGone() {
    current = nil
    inFlight.removeAll()
  }

  func acknowledge(_ seq: Int64) {
    inFlight.remove(seq)
    queue.removeAll { $0.seq == seq }
    scheduleSave()
    stopEngineIfDone()
  }

  /// The handler has failed [attempts] times for the event [seq]; the
  /// receiver tries it again and acknowledges it later.
  func failed(_ seq: Int64, attempts: Int) {
    guard let index = queue.firstIndex(where: { $0.seq == seq }) else { return }
    queue[index].setAttempts(attempts)
    scheduleSave()
  }

  /// The background isolate, [id], did not find the stored handler [handler]:
  /// it ends, and the waiting events stay for an app isolate, or for a
  /// background isolate once another handler is stored.
  func handlerMissing(_ id: Int, handler: Int64) {
    guard receivers.contains(where: { $0.id == id && $0.headless }) else { return }
    missingHandler = handler
    receivers.removeAll { $0.id == id }
    if current == id { receiverGone() }
    engineStarted = false
    DispatchQueue.main.async { WhereaboutsTrackingAlwaysBridge.stopBackground?() }
    flush()
  }

  /// The tracking stopped: the background isolate ends once it has handled
  /// what is left.
  func trackingEnded() {
    tracking = false
    stopEngineIfDone()
  }

  private func flush() {
    // The current receiver keeps the events while it is there, so that no
    // event is handled twice; a new one is chosen only when it is gone: an
    // app isolate with a handler first, else the background isolate.
    guard
      let receiver = receivers.first(where: { $0.id == current })
        ?? receivers.first(where: { !$0.headless }) ?? receivers.first
    else {
      if !queue.isEmpty { startEngine() }
      return
    }
    if current != receiver.id {
      current = receiver.id
      inFlight.removeAll()
    }
    for event in queue where !inFlight.contains(event.seq) {
      inFlight.insert(event.seq)
      receiver.port.send(event.json)
    }
  }

  private func startEngine() {
    guard !engineStarted, Store.shared.dispatcher != 0,
      missingHandler == 0 || missingHandler != Store.shared.handler
    else { return }
    engineStarted = true
    let dispatcher = Store.shared.dispatcher
    DispatchQueue.main.async {
      let started = WhereaboutsTrackingAlwaysBridge.startBackground?(dispatcher) ?? false
      if !started {
        BackgroundThread.shared.run { Delivery.shared.engineStarted = false }
      }
    }
  }

  /// Ends the background isolate once nothing is left for it: no tracking,
  /// no waiting event, and no event it is still handling (a handler that
  /// called stop keeps it until its events are done).
  private func stopEngineIfDone() {
    guard engineStarted, !tracking, queue.isEmpty, inFlight.isEmpty else { return }
    engineStarted = false
    receivers.removeAll { $0.headless }
    DispatchQueue.main.async { WhereaboutsTrackingAlwaysBridge.stopBackground?() }
  }
}

/// One region around the last position, monitored while tracking goes on
/// after the app has ended: when the device leaves it, iOS starts the app
/// again, sooner than for a significant location change. Used on
/// `BackgroundThread` only.
enum ResumeRegion {
  static let identifier = "whereabouts_tracking_always:resume"

  /// The radius in meters: the smallest that region monitoring handles
  /// reliably.
  static let radius: CLLocationDistance = 150

  /// A manager for removing the region; the monitored regions belong to the
  /// app, whatever manager started them.
  private static let manager = CLLocationManager()

  /// The centre of the region, once placed in this process.
  private static var center: CLLocation?

  /// Moves the region to [location], if it is precise enough for a region of
  /// this radius (a coarse fix could leave the device outside, where no exit
  /// comes) and has moved a third of the radius from the current centre.
  static func update(_ manager: CLLocationManager, around location: CLLocation) {
    // Not gated on isMonitoringAvailable, which reads false on simulators
    // that monitor regions: where monitoring is missing, iOS reports a
    // failure to the delegate and nothing else happens.
    guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= radius / 2,
      CLLocationCoordinate2DIsValid(location.coordinate)
    else { return }
    if let center, center.distance(from: location) < radius / 3 { return }
    center = location
    let region = CLCircularRegion(
      center: location.coordinate, radius: radius, identifier: identifier)
    region.notifyOnEntry = false
    region.notifyOnExit = true
    // Replaces the region with the same identifier.
    manager.startMonitoring(for: region)
  }

  static func remove() {
    center = nil
    for region in manager.monitoredRegions where region.identifier == identifier {
      manager.stopMonitoring(for: region)
    }
  }
}
