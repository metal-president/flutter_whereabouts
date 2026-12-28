import CoreLocation
import UIKit
import XCTest

@testable import whereabouts_geofence

/// The messages posted to Dart. A C function cannot capture context, so it
/// writes here.
private let postedLock = NSLock()
private var posted: [[String: Any]] = []

private let recordMessage: DartPost = { _, object in
  guard let object, let values = object.load(fromByteOffset: 24, as: UnsafeRawPointer?.self)
  else { return 0 }
  let data = Data(bytes: values, count: object.load(fromByteOffset: 16, as: Int.self))
  guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  else { return 0 }
  postedLock.lock()
  posted.append(json)
  postedLock.unlock()
  return 1
}

/// Region monitoring as iOS does it: the regions outlive the app's process.
private final class Phone {
  var regions: [String: CLCircularRegion] = [:]
  var isInside: [String: Bool] = [:]
  var started: [CLRegion] = []
  var asked: [CLRegion] = []
  var time = Date(timeIntervalSince1970: 1_800_000_000)
  var latitude = 35.0
  /// The geofences that iOS cannot start to monitor.
  var refused: Set<String> = []
  /// Whether Core Location knows the position.
  var hasPosition = true
  var accuracy = 5.0

  var location: CLLocation? {
    guard hasPosition else { return nil }
    return CLLocation(
      coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 139), altitude: 0,
      horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: time)
  }

  func contains(_ region: CLCircularRegion) -> Bool {
    region.contains(CLLocationCoordinate2D(latitude: latitude, longitude: 139))
  }
}

private final class PhoneManager: CLLocationManager {
  var phone: Phone!

  override var monitoredRegions: Set<CLRegion> { Set(phone.regions.values) }
  override var location: CLLocation? { phone.location }
  override var authorizationStatus: CLAuthorizationStatus { .authorizedAlways }
  override var accuracyAuthorization: CLAccuracyAuthorization { .fullAccuracy }
  override var maximumRegionMonitoringDistance: CLLocationDistance { 100_000 }

  override func startMonitoring(for region: CLRegion) {
    guard let circle = region as? CLCircularRegion else { return }
    phone.regions[region.identifier] = circle
    phone.isInside[region.identifier] = phone.contains(circle)
    phone.started.append(region)
  }

  override func stopMonitoring(for region: CLRegion) {
    phone.regions.removeValue(forKey: region.identifier)
  }

  override func requestState(for region: CLRegion) { phone.asked.append(region) }
}

/// The iOS geofencing code with a phone that the test moves. It runs in the
/// test's own instances, on the thread that the code uses.
final class GeofenceServiceTests: XCTestCase {
  private var phone: Phone!
  private var file: URL!
  private var service: GeofenceService!
  private var manager: PhoneManager!
  private var checks: [(CLLocation?) -> Void] = []
  private var seen = 0

  override func setUp() {
    phone = Phone()
    file = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
    postedLock.lock()
    posted = []
    postedLock.unlock()
    seen = 0
  }

  override func tearDown() {
    lock(false)
    try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    service = nil
  }

  // MARK: What the phone does

  private func onThread(_ block: @escaping () -> Void) { GeofenceThread.shared.sync(block) }

  /// iOS starts the app in the background, with an isolate that listens.
  private func startApp(answers: Bool = true) {
    onThread { [self] in
      checks = []
      service = GeofenceService(
        store: GeofenceStore(url: file),
        makeManager: { [self] in
          manager = PhoneManager()
          manager.phone = phone
          return manager
        },
        clock: { [phone] in phone!.time },
        requestPosition: { [self] _, _, done in checks.append(done) })
      service.launch(inBackground: true)
      service.startReceiving(1, engine: 1, headless: false, port: port)
      if !answers {
        phone.started = []
        phone.asked = []
      }
    }
    answer()
  }

  private var port: DartPort { DartPort(port: 1, post: recordMessage) }

  /// iOS answers what the app asked for.
  private func answer() {
    onThread { [self] in
      while !phone.started.isEmpty || !phone.asked.isEmpty {
        let started = phone.started
        phone.started = []
        for region in started {
          if phone.refused.contains(where: { region.identifier.hasSuffix("." + $0) }) {
            phone.regions.removeValue(forKey: region.identifier)
            service.locationManager(
              manager, monitoringDidFailFor: region,
              withError: CLError(.regionMonitoringFailure))
            continue
          }
          service.locationManager(manager, didStartMonitoringFor: region)
        }
        let asked = phone.asked
        phone.asked = []
        for region in asked {
          guard let circle = phone.regions[region.identifier] else { continue }
          service.locationManager(
            manager, didDetermineState: phone.contains(circle) ? .inside : .outside, for: circle)
        }
      }
    }
  }

  /// Moves the phone [after] seconds; iOS tells what it left and entered,
  /// [times] times. When the app [isEnded], iOS starts it to tell that.
  private func move(
    to latitude: Double, after seconds: TimeInterval = 60, times: Int = 1, isEnded: Bool = false
  ) {
    phone.time.addTimeInterval(seconds)
    phone.latitude = latitude
    var left: [CLRegion] = []
    var entered: [CLRegion] = []
    for (id, region) in phone.regions.sorted(by: { $0.key < $1.key }) {
      let isInside = phone.contains(region)
      if isInside != phone.isInside[id] {
        if isInside, region.notifyOnEntry { entered.append(region) }
        if !isInside, region.notifyOnExit { left.append(region) }
      }
      phone.isInside[id] = isInside
    }
    if isEnded { startApp() }
    for _ in 0..<times {
      onThread { [self] in
        for region in left { service.locationManager(manager, didExitRegion: region) }
        for region in entered { service.locationManager(manager, didEnterRegion: region) }
      }
      phone.time.addTimeInterval(1)
    }
    answer()
  }

  /// Before the first unlock the file cannot be read.
  private func lock(_ isLocked: Bool) {
    try? FileManager.default.setAttributes(
      [.posixPermissions: isLocked ? 0 : 0o600], ofItemAtPath: file.path)
  }

  private func unlock(
    _ names: [Notification.Name] = [UIApplication.protectedDataDidBecomeAvailableNotification],
    after seconds: TimeInterval = 3600
  ) {
    phone.time.addTimeInterval(seconds)
    lock(false)
    for name in names { NotificationCenter.default.post(name: name, object: nil) }
    answer()
  }

  /// Core Location answers the exit checks and rotations that wait.
  private func answerChecks(_ hasPosition: Bool = true) {
    onThread { [self] in
      let waiting = checks
      checks = []
      for done in waiting { done(hasPosition ? phone.location : nil) }
    }
    answer()
  }

  /// Core Location answers only the last one that waits.
  private func answerLastCheck() {
    onThread { [self] in checks.removeLast()(phone.location) }
    answer()
  }

  // MARK: What the app does

  /// Adds [geofences]; iOS tells first that the device is in [insideFirst].
  private func add(_ geofences: [[String: Any]], insideFirst: String? = nil) throws {
    try addTogether([geofences], insideFirst: insideFirst)
  }

  /// iOS tells an enter or exit of `home`, although nothing moved.
  private func tellAgain(isEntry: Bool, after seconds: TimeInterval = 1) throws {
    phone.time.addTimeInterval(seconds)
    let home = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    onThread { [self] in
      if isEntry {
        service.locationManager(manager, didEnterRegion: home)
      } else {
        service.locationManager(manager, didExitRegion: home)
      }
    }
  }

  /// Adds [geofences]; iOS tells an exit of `home` before it answers.
  private func addAndExit(_ geofences: [[String: Any]]) throws {
    let json = String(
      data: try JSONSerialization.data(withJSONObject: geofences), encoding: .utf8)!
    onThread { [self] in
      service.add(json, port)
      let home = phone.regions.values.first { $0.identifier.hasSuffix(".home") }!
      service.locationManager(manager, didExitRegion: home)
    }
    answer()
  }

  /// Several adds, none waiting for the one before. [between] runs after each
  /// but the last, before iOS answers.
  private func addTogether(
    _ adds: [[[String: Any]]], insideFirst: String? = nil, between: @escaping () -> Void = {}
  ) throws {
    let json = try adds.map {
      String(data: try JSONSerialization.data(withJSONObject: $0), encoding: .utf8)!
    }
    onThread { [self] in
      for (index, geofences) in json.enumerated() {
        if index > 0 { between() }
        service.add(geofences, port)
      }
      guard let insideFirst else { return }
      let first = phone.started.first { $0.identifier.hasSuffix("." + insideFirst) }!
      phone.started.removeAll { $0 === first }
      service.locationManager(manager, didStartMonitoringFor: first)
      service.locationManager(manager, didDetermineState: .inside, for: first)
    }
    answer()
  }

  private func geofence(
    _ id: String, _ latitude: Double, radius: Double = 200, initialTrigger: Bool = true,
    check: [String: Any]? = nil
  ) -> [String: Any] {
    [
      "id": id, "latitude": latitude, "longitude": 139, "radius": radius, "enter": true,
      "exit": true, "initialTrigger": initialTrigger, "exitCheck": check ?? NSNull(),
    ]
  }

  /// [count] geofences around `home`: the device is farther inside the larger
  /// ones, so the rotation prefers them.
  private func around(_ name: String, _ count: Int, radius: Double) -> [[String: Any]] {
    (0..<count).map { geofence("\(name)\($0)", 35, radius: radius) }
  }

  /// The events of [id] since the last call.
  private func events(of id: String) -> [String] { events().filter { $0.hasSuffix(" " + id) } }

  /// The events since the last call, such as `exit home`. Each is handled.
  private func events() -> [String] { eventsWithTime().map(\.0) }

  private func eventsWithTime() -> [(String, Date)] {
    onThread {}
    postedLock.lock()
    let new = posted[seen...].filter { $0["seq"] != nil }
    seen = posted.count
    postedLock.unlock()
    return new.map { event in
      onThread { [self] in service.acknowledge(event["seq"] as! Int) }
      let millis = (event["timestamp"] as! NSNumber).doubleValue
      return ("\(event["transition"]!) \(event["id"]!)", Date(timeIntervalSince1970: millis / 1000))
    }
  }

  /// 30 geofences 1.1 km apart, more than iOS monitors: `home`, `f1`, ...
  private var many: [[String: Any]] {
    (0..<30).map { geofence($0 == 0 ? "home" : "f\($0)", 35 + Double($0) / 100) }
  }

  /// The device is in the geofence, restarts, and the app starts before the
  /// first unlock.
  private func startLocked(_ geofences: [[String: Any]]) throws {
    startApp()
    try add(geofences)
    XCTAssertEqual(events(), ["enter home"])
    lock(true)
    startApp()
  }

  // MARK: Tests

  func testReportsEachTransitionOnce() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
    move(to: 35)
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAnExitBeforeTheFirstUnlockComesAfterItWithItsTime() throws {
    try startLocked([geofence("home", 35)])
    move(to: 35.1)
    let left = phone.time.addingTimeInterval(-1)
    XCTAssertEqual(events(), [])
    unlock()
    let after = eventsWithTime()
    XCTAssertEqual(after.map(\.0), ["exit home"])
    XCTAssertEqual(after.first?.1, left)
  }

  func testEventsBeforeTheUnlockComeOnceWithSeveralSignalsOfIt() throws {
    try startLocked([geofence("home", 35)])
    move(to: 35.1)
    unlock([
      UIApplication.protectedDataDidBecomeAvailableNotification,
      UIApplication.didBecomeActiveNotification,
    ])
    XCTAssertEqual(events(), ["exit home"])
  }

  func testTheNextTransitionAlsoBringsTheOnesBeforeTheUnlock() throws {
    try startLocked([geofence("home", 35)])
    move(to: 35.1)
    lock(false)
    move(to: 35)
    XCTAssertEqual(events(), ["exit home", "enter home"])
  }

  func testAnExitReportedTwiceBeforeTheUnlockComesOnce() throws {
    try startLocked([geofence("home", 35)])
    move(to: 35.1, times: 2)
    unlock()
    XCTAssertEqual(events(), ["exit home"])
  }

  func testTheSecondReportOfAnExitBringsItsPosition() throws {
    let check: [String: Any] = ["margin": 0, "timeoutMillis": 20_000, "reportIfUnknown": false]
    try startLocked([geofence("home", 35, check: check)])
    let home = try XCTUnwrap(phone.regions.values.first)
    phone.hasPosition = false
    move(to: 35.1)
    let left = phone.time.addingTimeInterval(-1)
    phone.time.addTimeInterval(60)
    phone.hasPosition = true
    onThread { [self] in service.locationManager(manager, didExitRegion: home) }
    unlock()
    let after = eventsWithTime()
    XCTAssertEqual(after.map(\.0), ["exit home"])
    XCTAssertEqual(after.first?.1, left)
  }

  func testAWorsePositionOfTheSecondReportChangesNothing() throws {
    let check: [String: Any] = ["margin": 0, "timeoutMillis": 20_000, "reportIfUnknown": false]
    try startLocked([geofence("home", 35, check: check)])
    let home = try XCTUnwrap(phone.regions.values.first)
    move(to: 35.01)
    phone.accuracy = 3000
    onThread { [self] in service.locationManager(manager, didExitRegion: home) }
    unlock()
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnExitWithinTheMarginCountsByItsLastPosition() throws {
    let check: [String: Any] = ["margin": 200, "timeoutMillis": 20_000, "reportIfUnknown": true]
    try startLocked([geofence("home", 35, check: check)])
    let home = try XCTUnwrap(phone.regions.values.first)
    // Some 20 m past the border, then somewhere farther away.
    move(to: 35.002)
    phone.latitude = 35.0045
    phone.accuracy = 310
    onThread { [self] in service.locationManager(manager, didExitRegion: home) }
    phone.accuracy = 5
    move(to: 35, after: 7200)
    unlock()
    XCTAssertEqual(events(), ["exit home", "enter home"])
  }

  func testAnExitHeldBackStaysKnownWhenOthersAreNearerAtTheUnlock() throws {
    let check: [String: Any] = ["margin": 0, "timeoutMillis": 20_000, "reportIfUnknown": false]
    startApp()
    try add(
      (0..<30).map { geofence($0 == 0 ? "home" : "f\($0)", 35 + Double($0) / 100, check: check) })
    XCTAssertEqual(events(), ["enter home"])
    phone.hasPosition = false
    move(to: 35.005)
    answerChecks(false)
    XCTAssertEqual(events(), [])
    phone.hasPosition = true
    lock(true)
    startApp()
    move(to: 35)
    // Not past the boundary.
    move(to: 35.155)
    unlock()
    XCTAssertEqual(events(), ["exit home"])
  }

  func testTheOpenedAppGetsTheEventsBeforeTheUnlock() throws {
    let hooks = (WhereaboutsGeofenceBridge.startBackground, WhereaboutsGeofenceBridge.stopBackground)
    defer {
      (WhereaboutsGeofenceBridge.startBackground, WhereaboutsGeofenceBridge.stopBackground) = hooks
    }
    var starts = 0
    WhereaboutsGeofenceBridge.startBackground = { _ in
      starts += 1
      return true
    }
    startApp()
    onThread { [self] in service.storeHandles(dispatcher: 5, handler: 6) }
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    lock(true)
    startApp()
    onThread { [self] in service.stopReceiving(1) }
    move(to: 35.1)
    unlock([
      UIApplication.protectedDataDidBecomeAvailableNotification,
      UIApplication.didBecomeActiveNotification,
    ])
    let done = expectation(description: "main")
    DispatchQueue.main.async { done.fulfill() }
    wait(for: [done], timeout: 5)
    // The test runs in the foreground: its isolate is about to listen.
    XCTAssertEqual(starts, 0)
    onThread { [self] in service.startReceiving(2, engine: 1, headless: false, port: port) }
    XCTAssertEqual(events(), ["exit home"])
  }

  func testEveryChangeBeforeTheUnlockComes() throws {
    try startLocked([geofence("home", 35)])
    move(to: 35.1)
    move(to: 35)
    move(to: 35.1)
    unlock()
    XCTAssertEqual(events(), ["exit home", "enter home", "exit home"])
  }

  func testKeepsTheLastHundredBeforeTheUnlock() throws {
    try startLocked([geofence("home", 35)])
    for _ in 0..<60 {
      move(to: 35.1)
      move(to: 35)
    }
    unlock()
    XCTAssertEqual(events().count, 100)
  }

  func testTheExitCheckGoesByTheTimesBeforeTheUnlock() throws {
    let check: [String: Any] = ["margin": 0, "timeoutMillis": 20_000, "reportIfUnknown": true]
    try startLocked([geofence("home", 35, check: check)])
    phone.hasPosition = false
    // Back before the check would have ended.
    move(to: 35.1)
    move(to: 35, after: 5)
    // Out for hours.
    move(to: 35.1, after: 3600)
    let left = phone.time.addingTimeInterval(-1)
    move(to: 35, after: 7200)
    unlock()
    let after = eventsWithTime()
    XCTAssertEqual(after.map(\.0), ["exit home", "enter home"])
    XCTAssertEqual(after.first?.1, left)
  }

  func testAnUnsureExitBeforeTheUnlockIsCheckedAfterIt() throws {
    let check: [String: Any] = ["margin": 0, "timeoutMillis": 20_000, "reportIfUnknown": false]
    try startLocked([geofence("home", 35, check: check)])
    phone.hasPosition = false
    move(to: 35.1)
    let left = phone.time.addingTimeInterval(-1)
    unlock()
    XCTAssertEqual(events(), [])
    phone.hasPosition = true
    answerChecks()
    let after = eventsWithTime()
    XCTAssertEqual(after.map(\.0), ["exit home"])
    XCTAssertEqual(after.first?.1, left)
  }

  func testAnEnterBeforeTheUnlockEndsAnExitHeldBack() throws {
    let check: [String: Any] = ["margin": 1000, "timeoutMillis": 20_000, "reportIfUnknown": false]
    startApp()
    try add([geofence("home", 35, check: check)])
    XCTAssertEqual(events(), ["enter home"])
    // 500 m away: between the border and the margin.
    move(to: 35.0063)
    answerChecks()
    XCTAssertEqual(events(), [])
    lock(true)
    startApp()
    move(to: 35)
    unlock()
    XCTAssertEqual(events(), [])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
  }

  func testLeavingTheBoundaryBeforeTheUnlockChoosesAgain() throws {
    try startLocked(many)
    move(to: 35.25)
    unlock()
    answerChecks()
    XCTAssertEqual(events().sorted(), ["enter f25", "exit home"])
  }

  func testWithoutItsHandlerTheBackgroundIsolateEndsAndTheEventsWait() throws {
    let hooks = (WhereaboutsGeofenceBridge.startBackground, WhereaboutsGeofenceBridge.stopBackground)
    defer {
      (WhereaboutsGeofenceBridge.startBackground, WhereaboutsGeofenceBridge.stopBackground) = hooks
    }
    var starts = 0
    var stops = 0
    WhereaboutsGeofenceBridge.startBackground = { _ in
      starts += 1
      return true
    }
    WhereaboutsGeofenceBridge.stopBackground = { stops += 1 }
    func settle() {
      let done = expectation(description: "main")
      DispatchQueue.main.async { done.fulfill() }
      wait(for: [done], timeout: 5)
    }

    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    onThread { [self] in
      service.storeHandles(dispatcher: 5, handler: 6)
      service.stopReceiving(1)
    }
    move(to: 35.1)
    settle()
    XCTAssertEqual(starts, 1)
    onThread { [self] in
      service.startReceiving(2, engine: 2, headless: true, port: port)
      // It did not find the handler.
      service.stopReceiving(2)
    }
    settle()
    XCTAssertEqual(stops, 1)
    // Sent to it, and not handled.
    seen = posted.count
    move(to: 35)
    settle()
    XCTAssertEqual(starts, 1)
    // The app gets both. Started again for a handler that it sets.
    onThread { [self] in service.startReceiving(3, engine: 3, headless: false, port: port) }
    XCTAssertEqual(events(), ["exit home", "enter home"])
    onThread { [self] in
      service.storeHandles(dispatcher: 5, handler: 7)
      service.stopReceiving(3)
    }
    move(to: 35.1)
    settle()
    XCTAssertEqual(starts, 2)
    // Removed, seen as none by the isolate, and stored again.
    onThread { [self] in
      service.startReceiving(4, engine: 4, headless: true, port: port)
      service.storeHandles(dispatcher: 0, handler: 0)
      service.storeHandles(dispatcher: 5, handler: 7)
      service.stopReceiving(4)
    }
    settle()
    XCTAssertEqual(starts, 3)
  }

  func testATransitionThatStartsTheAppAndIsReportedAgainComesOnce() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    move(to: 35.1, times: 3, isEnded: true)
    XCTAssertEqual(events(), ["exit home"])
    move(to: 35, times: 3, isEnded: true)
    XCTAssertEqual(events(), ["enter home"])
    // Also when the app ends in between.
    let home = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    startApp()
    onThread { [self] in service.locationManager(manager, didEnterRegion: home) }
    XCTAssertEqual(events(), [])
  }

  func testAfterTheInitialEnterRepeatsAreNotReported() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    let home = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    for _ in 0..<2 {
      phone.time.addTimeInterval(1)
      onThread { [self] in service.locationManager(manager, didEnterRegion: home) }
    }
    XCTAssertEqual(events(), [])
    // Much later it is not a repeat: iOS did not report the exit.
    phone.time.addTimeInterval(600)
    onThread { [self] in service.locationManager(manager, didEnterRegion: home) }
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAfterAFailedAddTheEnterOfTheAddIsNotReportedAgain() throws {
    startApp()
    var home = geofence("home", 35)
    home["initialTrigger"] = false
    try add([home])
    XCTAssertEqual(events(), [])
    phone.refused = ["other"]
    try add([geofence("home", 35), geofence("other", 35)], insideFirst: "home")
    XCTAssertEqual(events(), ["enter home"])
    let region = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    phone.time.addTimeInterval(1)
    onThread { [self] in service.locationManager(manager, didEnterRegion: region) }
    XCTAssertEqual(events(), [])
  }

  func testAnEnterDuringAFailedAddThatTheAppDidNotGetComesWhenItIsReportedAgain() throws {
    startApp()
    try add([geofence("home", 35)])
    move(to: 35.1)
    XCTAssertEqual(events(), ["enter home", "exit home"])
    phone.refused = ["other"]
    phone.hasPosition = false
    phone.latitude = 35
    let region = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    let json = String(
      data: try JSONSerialization.data(withJSONObject: [
        geofence("home", 35, initialTrigger: false, check: ["margin": 0]), geofence("other", 36),
      ]), encoding: .utf8)!
    onThread { [self] in
      service.add(json, port)
      // An exit, and back inside while it is checked.
      service.locationManager(manager, didExitRegion: region)
      service.locationManager(manager, didEnterRegion: region)
    }
    answer()
    XCTAssertEqual(events(), [])
    phone.time.addTimeInterval(1)
    onThread { [self] in service.locationManager(manager, didEnterRegion: region) }
    XCTAssertEqual(events(), ["enter home"])
  }

  func testWhenAMoveToAnotherPlaceFailsTheNextEnterComes() throws {
    startApp()
    phone.latitude = 35.1
    try add([geofence("home", 35)])
    phone.refused = ["other"]
    try add([geofence("home", 35.1), geofence("other", 35)], insideFirst: "home")
    XCTAssertEqual(events(), ["enter home"])
    move(to: 35)
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAnExitWhoseCheckTheEndOfTheAppCutOffComes() throws {
    startApp()
    var home = geofence("home", 35, check: ["margin": 0])
    home["initialTrigger"] = false
    try add([home, geofence("near", 35, radius: 50_000)])
    XCTAssertEqual(events(), ["enter near"])
    phone.hasPosition = false
    move(to: 35.1)
    // Stores the state while the check runs.
    try add([geofence("far", 37)])
    phone.hasPosition = true
    let region = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    startApp()
    onThread { [self] in service.locationManager(manager, didExitRegion: region) }
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnExitThatWasNotConfirmedIsCheckedWhenItComesAgain() throws {
    startApp()
    try add([geofence("home", 35, check: ["margin": 0, "reportIfUnknown": false])])
    move(to: 35.1)
    XCTAssertEqual(events(), ["enter home", "exit home"])
    // Back and out again; iOS does not report the enter.
    phone.time.addTimeInterval(600)
    let region = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    phone.hasPosition = false
    onThread { [self] in service.locationManager(manager, didExitRegion: region) }
    // Again while the check runs: a new check.
    onThread { [self] in service.locationManager(manager, didExitRegion: region) }
    XCTAssertEqual(checks.count, 2)
    answerChecks(false)
    XCTAssertEqual(events(), [])
    phone.time.addTimeInterval(60)
    phone.hasPosition = true
    for _ in 0..<2 {
      onThread { [self] in service.locationManager(manager, didExitRegion: region) }
    }
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnEnterThatAFailedAddDidNotWantComesWhenItIsReportedAgain() throws {
    startApp()
    phone.latitude = 35.1
    try add([geofence("home", 35)])
    phone.refused = ["other"]
    var quiet = geofence("home", 35)
    quiet["enter"] = false
    let json = String(
      data: try JSONSerialization.data(withJSONObject: [quiet, geofence("other", 36)]),
      encoding: .utf8)!
    let region = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    phone.latitude = 35
    onThread { [self] in
      service.add(json, port)
      service.locationManager(manager, didEnterRegion: region)
    }
    answer()
    phone.time.addTimeInterval(1)
    onThread { [self] in service.locationManager(manager, didEnterRegion: region) }
    XCTAssertEqual(events(), ["enter home"])
  }

  func testARepeatDuringACheckStartsItAgainAlsoSoonAfterAnotherExit() throws {
    startApp()
    try add([geofence("home", 35, check: ["margin": 0, "reportIfUnknown": false])])
    move(to: 35.1)
    move(to: 35)
    XCTAssertEqual(events(), ["enter home", "exit home", "enter home"])
    phone.hasPosition = false
    move(to: 35.1, times: 2)
    XCTAssertEqual(checks.count, 2)
    phone.hasPosition = true
    answerChecks()
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAfterAFailedAddTheTimesOfBeforeDoNotCount() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    let region = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    // The device leaves while the add runs, but iOS does not tell.
    phone.refused = ["other"]
    var changed = geofence("home", 35, check: ["margin": 0])
    changed["initialTrigger"] = false
    try add([changed, geofence("other", 36)])
    phone.time.addTimeInterval(60)
    onThread { [self] in service.locationManager(manager, didEnterRegion: region) }
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAnExitAfterAnUnmonitoredReturnIsNotARepeat() throws {
    startApp()
    var geofences = many
    geofences[0]["enter"] = false
    try add(geofences)
    XCTAssertEqual(events(), [])
    move(to: 35.004)
    XCTAssertEqual(events(), ["exit home"])
    // Left out, and back in it when the app starts.
    move(to: 35.25)
    answerChecks()
    XCTAssertFalse(phone.regions.keys.contains { $0.hasSuffix(".home") })
    phone.latitude = 35
    startApp()
    _ = events()
    move(to: 35.004)
    XCTAssertEqual(events().filter { $0.hasSuffix("home") }, ["exit home"])
  }

  func testAnEnterBeforeTheUnlockThatTheStateToldTooComesOnce() throws {
    try startLocked([geofence("home", 35)])
    let new = String(
      data: try JSONSerialization.data(withJSONObject: [geofence("new", 35.1)]), encoding: .utf8)!
    phone.latitude = 35.1
    onThread { [self] in
      service.add(new, port)
      let region = phone.regions.values.first { $0.identifier.hasSuffix(".new") }!
      service.locationManager(manager, didEnterRegion: region)
    }
    phone.time.addTimeInterval(1)
    answer()
    unlock()
    XCTAssertEqual(events().filter { $0.hasSuffix("new") }, ["enter new"])
  }

  func testAnEnterAfterItWasNotMonitoredIsNotARepeat() throws {
    startApp()
    onThread { [self] in service.setRotation("newest", port) }
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    let others = (0..<20).map { geofence("n\($0)", 36) }
    try add(others)
    XCTAssertFalse(phone.regions.keys.contains { $0.hasSuffix(".home") })
    // Left unnoticed; monitored again once the others are removed.
    phone.latitude = 35.1
    onThread { [self] in service.remove("[\"n0\", \"n1\"]", port) }
    answer()
    XCTAssertTrue(phone.regions.keys.contains { $0.hasSuffix(".home") })
    XCTAssertEqual(events(), [])
    move(to: 35)
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAnExitAfterIOSLostTheRegionIsNotARepeat() throws {
    startApp()
    try add([geofence("home", 35)])
    move(to: 35.1)
    XCTAssertEqual(events(), ["enter home", "exit home"])
    // Back in it unnoticed.
    phone.regions = [:]
    phone.latitude = 35
    startApp()
    XCTAssertEqual(events(), [])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnExitAfterALostRegionWasAddedAgainIsNotARepeat() throws {
    startApp()
    var home = geofence("home", 35)
    home["enter"] = false
    try add([home])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
    phone.regions = [:]
    phone.latitude = 35
    try add([home])
    XCTAssertEqual(events(), [])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnExitAfterALostRegionWasAddedBeforeTheUnlockIsNotARepeat() throws {
    startApp()
    let home = geofence("home", 35, initialTrigger: false)
    try add([home])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
    // Back in it unnoticed.
    lock(true)
    phone.regions = [:]
    phone.latitude = 35
    startApp()
    for _ in 0..<2 { try add([home]) }
    unlock(after: 10)
    XCTAssertEqual(events(), [])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnExitAfterAFailedAddMadeRoomIsNotARepeat() throws {
    startApp()
    onThread { [self] in service.setRotation("newest", port) }
    try add([geofence("home", 35)])
    move(to: 35.1)
    XCTAssertEqual(events(), ["enter home", "exit home"])
    // Back in it while it is not monitored.
    phone.refused = ["n19"]
    phone.latitude = 35
    try add((0..<20).map { geofence("n\($0)", 36) })
    XCTAssertTrue(phone.regions.keys.contains { $0.hasSuffix(".home") })
    XCTAssertEqual(events(), [])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnExitSoonAfterTheUnlockIsNotARepeatOfOneLongBefore() throws {
    try startLocked([geofence("home", 35, check: ["margin": 0])])
    phone.hasPosition = false
    move(to: 35.1)
    unlock()
    // The check ends after the unlock.
    answerChecks(false)
    XCTAssertEqual(events(), ["exit home"])
    // Back in it unnoticed, and out again.
    phone.time.addTimeInterval(180)
    let region = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    onThread { [self] in service.locationManager(manager, didExitRegion: region) }
    answerChecks(false)
    XCTAssertEqual(events(), ["exit home"])
  }




  func testAnExitOfBeforeTheUnlockThatComesTwiceAfterItIsReportedOnce() throws {
    try startLocked([geofence("home", 35, check: ["margin": 0])])
    phone.hasPosition = false
    move(to: 35.1)
    unlock()
    // Settles the check, which still waits for a position.
    phone.hasPosition = true
    try tellAgain(isEntry: false)
    XCTAssertEqual(events(), ["exit home"])
    try tellAgain(isEntry: false)
    XCTAssertEqual(events(), [])
  }

  func testTheLastTellingBeforeTheUnlockCountsForOneThatComesAgain() throws {
    try startLocked([geofence("home", 35, check: ["margin": 0])])
    phone.hasPosition = false
    move(to: 35.1)
    try tellAgain(isEntry: false, after: 270)
    unlock(after: 30)
    phone.time.addTimeInterval(20)
    answerChecks(false)
    XCTAssertEqual(events(), ["exit home"])
    // More than 5 minutes after the first one, but not after the last.
    try tellAgain(isEntry: false)
    answerChecks(false)
    XCTAssertEqual(events(), [])
  }

  func testTheLastEnterBeforeTheUnlockCountsForOneThatComesAgain() throws {
    try startLocked([geofence("home", 35)])
    move(to: 35.1)
    move(to: 35)
    try tellAgain(isEntry: true, after: 270)
    unlock(after: 50)
    XCTAssertEqual(events(), ["exit home", "enter home"])
    try tellAgain(isEntry: true)
    XCTAssertEqual(events(), [])
  }

  func testAfterAFailedChangeToASmallerRadiusTheEnterIsNotReportedAgain() throws {
    startApp()
    try add([geofence("home", 35, initialTrigger: false)])
    phone.refused = ["other"]
    try add([geofence("home", 35, radius: 100), geofence("other", 36)], insideFirst: "home")
    XCTAssertEqual(events(), ["enter home"])
    // Inside of the smaller one is inside of the larger one too.
    try tellAgain(isEntry: true)
    XCTAssertEqual(events(), [])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAfterAFailedChangeToALargerRadiusTheEnterComes() throws {
    startApp()
    try add([geofence("home", 35, initialTrigger: false)])
    phone.refused = ["other"]
    try add([geofence("home", 35, radius: 300), geofence("other", 36)], insideFirst: "home")
    XCTAssertEqual(events(), ["enter home"])
    // Inside of the larger one says nothing about the smaller one.
    try tellAgain(isEntry: true)
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAfterAFailedChangeToALargerRadiusTheExitIsNotReportedAgain() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    phone.refused = ["other"]
    try addAndExit([geofence("home", 35, radius: 300), geofence("other", 36)])
    XCTAssertEqual(events(), ["exit home"])
    // Outside of the larger one is outside of the smaller one too.
    try tellAgain(isEntry: false)
    XCTAssertEqual(events(), [])
    try tellAgain(isEntry: true)
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAfterAFailedChangeToASmallerRadiusTheExitComes() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    phone.refused = ["other"]
    try addAndExit([geofence("home", 35, radius: 100), geofence("other", 36)])
    XCTAssertEqual(events(), ["exit home"])
    // Outside of the smaller one says nothing about the larger one.
    try tellAgain(isEntry: false)
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnEnterThatAFailedChangeOfTheRadiusDidNotWantComesWhenAddedAgain() throws {
    startApp()
    phone.latitude = 35.1
    try add([geofence("home", 35)])
    phone.refused = ["other"]
    var smaller = geofence("home", 35, radius: 100)
    smaller["enter"] = false
    phone.latitude = 35
    let json = String(
      data: try JSONSerialization.data(withJSONObject: [smaller, geofence("other", 36)]),
      encoding: .utf8)!
    onThread { [self] in
      service.add(json, port)
      let home = phone.regions.values.first { $0.identifier.hasSuffix(".home") }!
      service.locationManager(manager, didEnterRegion: home)
    }
    answer()
    XCTAssertEqual(events(), [])
    // The app does not know yet that the device is inside.
    phone.refused = []
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAnExitCheckedDuringAFailedAddDoesNotCountForTheNextOne() throws {
    let check: [String: Any] = ["margin": 0, "reportIfUnknown": false]
    for radius in [100.0, 200.0] {
      startApp()
      phone.latitude = 35
      phone.refused = []
      try add([geofence("home", 35, initialTrigger: false, check: check)])
      phone.hasPosition = false
      phone.refused = ["other"]
      let json = String(
        data: try JSONSerialization.data(withJSONObject: [
          geofence("home", 35, radius: radius, check: check), geofence("other", 36),
        ]), encoding: .utf8)!
      onThread { [self] in
        service.add(json, port)
        let home = phone.started.first { $0.identifier.hasSuffix(".home") }!
        phone.started.removeAll { $0 === home }
        service.locationManager(manager, didStartMonitoringFor: home)
        service.locationManager(manager, didDetermineState: .inside, for: home)
        service.locationManager(manager, didDetermineState: .outside, for: home)
      }
      answer()
      XCTAssertEqual(events(), ["enter home"])
      onThread { [self] in checks = [] }
      // The second one checks again, with more time for a position.
      try tellAgain(isEntry: false, after: 60)
      try tellAgain(isEntry: false, after: 15)
      onThread { [self] in checks.removeFirst()(nil) }
      phone.latitude = 35.1
      phone.hasPosition = true
      answerChecks()
      XCTAssertEqual(events(), ["exit home"], "\(radius)")
      onThread { [self] in service.remove("[\"home\"]", port) }
    }
  }

  func testRightAfterAFailedMoveToAnotherPlaceTheEnterComes() throws {
    startApp()
    phone.latitude = 35.1
    try add([geofence("home", 35)])
    phone.refused = ["other"]
    try add([geofence("home", 35.1), geofence("other", 35)], insideFirst: "home")
    XCTAssertEqual(events(), ["enter home"])
    try tellAgain(isEntry: true, after: 30)
    XCTAssertEqual(events(), ["enter home"])
  }

  func testOutInAndOutWithinMinutesAllCome() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    for _ in 0..<2 {
      move(to: 35.1, after: 5, times: 2)
      XCTAssertEqual(events(), ["exit home"])
      move(to: 35, after: 5, times: 2)
      XCTAssertEqual(events(), ["enter home"])
    }
  }

  func testAnEnterAfterAnExitHeldBackIsNotReportedWhenItComesAgain() throws {
    startApp()
    try add([geofence("home", 35, check: ["margin": 0, "timeoutMillis": 20000, "reportIfUnknown": false])])
    XCTAssertEqual(events(), ["enter home"])
    phone.time.addTimeInterval(600)
    phone.hasPosition = false
    move(to: 35.1, times: 2)
    // Not known where the device is: held back.
    answerChecks(false)
    XCTAssertEqual(events(), [])
    move(to: 35, times: 3)
    XCTAssertEqual(events(), [])
    phone.hasPosition = true
    move(to: 35.1, times: 2)
    XCTAssertEqual(events(), ["exit home"])
  }

  func testEnteringAGeofenceLeftOutWhileTheAppIsEndedComes() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    move(to: 35.25, isEnded: true)
    answerChecks()
    XCTAssertEqual(events().sorted(), ["enter f25", "exit home"])
    // Not again at the next start.
    startApp()
    answerChecks()
    XCTAssertEqual(events(), [])
  }

  func testWhenTheAppEndsBeforeTheAnswerTheNextStartAsksAgain() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    // Opened by the user, and closed at once.
    phone.latitude = 35.25
    startApp(answers: false)
    XCTAssertEqual(events(), [])
    // iOS has the region: it is not started again, which could fail.
    phone.refused = ["f25"]
    startApp()
    XCTAssertEqual(events(), ["enter f25"])
    startApp()
    XCTAssertEqual(events(), [])
  }

  func testAReplacementThatFailsDoesNotLoseTheEnter() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    phone.latitude = 35.25
    startApp(answers: false)
    phone.refused = ["other"]
    try add([geofence("f25", 35.25, radius: 300), geofence("other", 35.25)])
    // From the state of the new or the old one, but not of both.
    XCTAssertEqual(events(of: "f25"), ["enter f25"])
    startApp()
    XCTAssertEqual(events(), [])
  }

  func testAReplacementThatFailsAfterTheEnterDoesNotReportItAgain() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    phone.latitude = 35.25
    startApp(answers: false)
    phone.refused = ["other"]
    // The answer for the new one comes before the other one fails.
    try add(
      [geofence("f25", 35.25, radius: 300), geofence("other", 35.25)], insideFirst: "f25")
    XCTAssertEqual(events(of: "f25"), ["enter f25"])
  }

  func testAnExitThatComesAfterItWasLeftOutDoesNotLoseTheNextEnter() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    let home = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    // The boundary's exit comes first.
    phone.latitude = 35.25
    onThread { [self] in
      let boundary = CLCircularRegion(
        center: home.center, radius: 1, identifier: Rotation.boundaryId)
      service.locationManager(manager, didExitRegion: boundary)
    }
    answerChecks()
    XCTAssertNil(phone.regions[home.identifier])
    for _ in 0..<2 {
      onThread { [self] in service.locationManager(manager, didExitRegion: home) }
      phone.time.addTimeInterval(1)
    }
    XCTAssertEqual(events().sorted(), ["enter f25", "exit home"])
    phone.latitude = 35
    startApp()
    XCTAssertEqual(events(), ["enter home"])
  }

  func testTwoAddsThatFailTogetherReportNothingTwice() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    phone.refused = ["n0"]
    let nearer = around("n", 25, radius: 1000)
    try addTogether([nearer, nearer])
    XCTAssertEqual(events(of: "home"), [])
    startApp()
    XCTAssertEqual(events(of: "home"), [])
  }

  func testTwoFailedAddsThatBothLeaveAGeofenceOutReportNoEnter() throws {
    startApp()
    try add([geofence("home", 35, initialTrigger: false)])
    phone.refused = ["n0", "m0"]
    try addTogether([around("n", 25, radius: 1000), around("m", 25, radius: 1500)])
    XCTAssertEqual(phone.regions.count, 1)
    XCTAssertEqual(events(of: "home"), [])
    startApp()
    XCTAssertEqual(events(of: "home"), [])
  }

  func testAFailedAddThatFreesRegionsDuringAnotherReportsNoEnter() throws {
    startApp()
    try add([geofence("home", 35, initialTrigger: false)])
    phone.refused = ["n0", "m0"]
    // Only both together leave it out.
    try addTogether([around("n", 10, radius: 1000), around("m", 15, radius: 1500)])
    XCTAssertEqual(phone.regions.count, 1)
    XCTAssertEqual(events(of: "home"), [])
  }

  func testAnExitHeldBackStaysSoAfterTwoFailedAdds() throws {
    let check: [String: Any] = ["margin": 1000, "timeoutMillis": 20_000, "reportIfUnknown": false]
    startApp()
    onThread { [self] in service.setRotation("newest", port) }
    try add([geofence("home", 35, check: check)])
    // 500 m away: between the border and the margin.
    move(to: 35.0063)
    answerChecks()
    XCTAssertEqual(events(), ["enter home"])
    phone.refused = ["n0", "m0"]
    try addTogether([around("n", 20, radius: 200), around("m", 20, radius: 200)])
    // With the circle that tells when it goes on.
    XCTAssertEqual(phone.regions.count, 2)
    move(to: 35.1)
    XCTAssertEqual(events(of: "home"), ["exit home"])
  }

  func testTwoFailedReplacementsDoNotLoseTheEnter() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    phone.latitude = 35.25
    startApp(answers: false)
    phone.refused = ["n0", "m0"]
    try addTogether([
      [geofence("f25", 35.25, radius: 300), geofence("n0", 35.25)],
      [geofence("f25", 35.25, radius: 400), geofence("m0", 35.25)],
    ])
    XCTAssertEqual(events(of: "f25"), ["enter f25"])
    startApp()
    XCTAssertEqual(events(), [])
  }

  func testAnEnterDuringTwoFailedAddsIsNotReportedAgain() throws {
    phone.latitude = 35.1
    startApp()
    try add([geofence("home", 35)])
    phone.refused = ["n0", "m0"]
    try addTogether([
      [geofence("home", 35), geofence("n0", 36)],
      [geofence("home", 35, radius: 300), geofence("m0", 36)],
    ]) { [self] in
      phone.latitude = 35
      let home = phone.regions.values.first { $0.identifier.hasSuffix(".home") }!
      service.locationManager(manager, didEnterRegion: home)
    }
    XCTAssertEqual(events(), ["enter home"])
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), [])
  }

  func testAFailedReplacementBeforeTheInitialStateDoesNotLoseTheEnter() throws {
    startApp()
    phone.refused = ["n0"]
    try addTogether([
      [geofence("home", 35)], [geofence("home", 35, radius: 300), geofence("n0", 36)],
    ]) { [self] in
      // Started, but its state is not known yet.
      service.locationManager(manager, didStartMonitoringFor: phone.started.removeFirst())
      phone.asked = []
    }
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAPositionFarOffDuringTheExitCheckReportsNoEnter() throws {
    let check: [String: Any] = ["margin": 0, "timeoutMillis": 20_000, "reportIfUnknown": false]
    startApp()
    try add([geofence("home", 35, initialTrigger: false, check: check)] + many.dropFirst())
    XCTAssertEqual(events(), [])
    // Leaves `home` and the boundary; the boundary's position comes first.
    phone.accuracy = 50_000
    move(to: 35.25)
    answerLastCheck()
    XCTAssertNil(phone.regions.keys.first { $0.hasSuffix(".home") })
    phone.accuracy = 5
    move(to: 35, after: 5)
    answerLastCheck()
    XCTAssertNotNil(phone.regions.keys.first { $0.hasSuffix(".home") })
    answerChecks()
    XCTAssertEqual(events(of: "home"), [])
    move(to: 35.1)
    XCTAssertEqual(events(of: "home"), ["exit home"])
  }

  func testAStateAndAnEventDuringTheExitCheckReportNoEnter() throws {
    let check: [String: Any] = ["margin": 0, "timeoutMillis": 20_000, "reportIfUnknown": false]
    for isStateFirst in [true, false] {
      setUp()
      startApp()
      try add([geofence("home", 35, initialTrigger: false, check: check)] + many.dropFirst())
      phone.accuracy = 50_000
      move(to: 35.25)
      answerLastCheck()
      phone.accuracy = 5
      move(to: 35, after: 5)
      onThread { [self] in checks.removeLast()(phone.location) }
      let home = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
      if isStateFirst { answer() }
      onThread { [self] in service.locationManager(manager, didEnterRegion: home) }
      answer()
      XCTAssertEqual(events(of: "home"), [])
    }
  }

  func testAnExitOfAFailedReplacementDoesNotLoseTheEnter() throws {
    // 150 m from the center.
    phone.latitude = 35.00135
    startApp()
    phone.refused = ["n0"]
    let adds = try [
      [geofence("home", 35, radius: 300)],
      [geofence("home", 35, radius: 100), geofence("n0", 36)],
    ].map { String(data: try JSONSerialization.data(withJSONObject: $0), encoding: .utf8)! }
    onThread { [self] in
      for json in adds { service.add(json, port) }
      // The exit of the smaller one comes before the other one fails.
      let home = phone.regions.values.first { $0.identifier.hasSuffix(".home") }!
      service.locationManager(manager, didExitRegion: home)
    }
    answer()
    XCTAssertEqual(events(), ["exit home", "enter home"])
  }

  func testAFailedAddThatStopsAGeofenceBeforeItsStateDoesNotLoseTheEnter() throws {
    startApp()
    phone.refused = ["n0"]
    try addTogether([[geofence("home", 35)], around("n", 25, radius: 1000)]) { [self] in
      service.locationManager(manager, didStartMonitoringFor: phone.started.removeFirst())
      phone.asked = []
    }
    XCTAssertEqual(events(of: "home"), ["enter home"])
  }

  func testAFailedReplacementKeepsAskingAfterAnExit() throws {
    startApp()
    try add([geofence("home", 35, initialTrigger: false)])
    move(to: 35.1)
    XCTAssertEqual(events(), ["exit home"])
    // iOS lost the region, and the device came back.
    phone.regions = [:]
    phone.latitude = 35
    phone.refused = ["n0"]
    try addTogether([
      [geofence("home", 35, initialTrigger: false)],
      [geofence("home", 35, radius: 300, initialTrigger: false), geofence("n0", 36)],
    ])
    XCTAssertEqual(events(), ["enter home"])
  }

  func testAFailedReplacementKeepsAskingWhetherTheDeviceLeft() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    // iOS lost the region, and the device left.
    phone.regions = [:]
    phone.latitude = 35.1
    phone.refused = ["n0"]
    try addTogether([
      [geofence("home", 35)], [geofence("home", 35, radius: 300), geofence("n0", 36)],
    ])
    XCTAssertEqual(events(), ["exit home"])
  }

  func testAnEnterDuringACheckAfterAnExitIsReportedOnce() throws {
    let check: [String: Any] = ["margin": 0, "timeoutMillis": 20_000, "reportIfUnknown": false]
    startApp()
    try add([geofence("home", 35, check: check)] + many.dropFirst())
    move(to: 35.01)
    XCTAssertEqual(events(of: "home"), ["enter home", "exit home"])
    let home = try XCTUnwrap(phone.regions.values.first { $0.identifier.hasSuffix(".home") })
    // The exit once more, from an imprecise position far off.
    phone.accuracy = 50_000
    phone.time.addTimeInterval(600)
    onThread { [self] in service.locationManager(manager, didExitRegion: home) }
    move(to: 35.25)
    answerLastCheck()
    phone.accuracy = 5
    move(to: 35, after: 5)
    answerLastCheck()
    onThread { [self] in service.locationManager(manager, didEnterRegion: home) }
    XCTAssertEqual(events(of: "home"), ["enter home"])
  }

  func testLeftOutWithoutAPositionNothingIsReportedAtTheNextStart() throws {
    phone.hasPosition = false
    phone.latitude = 35.25
    startApp()
    try add((0..<30).map { geofence("f\($0)", 35 + Double($0) / 100, initialTrigger: false) })
    phone.hasPosition = true
    startApp()
    XCTAssertEqual(events(), [])
  }

  func testLeftOutByAnOldPositionNothingIsReportedAtTheNextStart() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    phone.hasPosition = false
    phone.latitude = 36
    try add([geofence("far", 36, initialTrigger: false)])
    phone.hasPosition = true
    startApp()
    XCTAssertNotNil(phone.regions.keys.first { $0.hasSuffix(".far") })
    XCTAssertEqual(events(), [])
  }

  func testLeftOutWithoutAPositionTheInitialEnterComesAtTheNextStart() throws {
    phone.hasPosition = false
    phone.latitude = 35.25
    startApp()
    try add(many)
    phone.hasPosition = true
    startApp()
    XCTAssertEqual(events(), ["enter f25"])
  }

  func testWhatAFailedAddMadeTheRotationLeaveOutIsNotReportedAgain() throws {
    startApp()
    try add([geofence("home", 35)])
    XCTAssertEqual(events(), ["enter home"])
    // All nearer: the device is at the center of them.
    phone.refused = ["n0"]
    try add(around("n", 25, radius: 1000))
    XCTAssertEqual(events(of: "home"), [])
    XCTAssertEqual(phone.regions.count, 1)
    startApp()
    XCTAssertEqual(events(), [])
  }

  func testARegionThatIosLostIsMonitoredAgainQuietly() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    let lost = try XCTUnwrap(phone.regions.keys.first { $0.hasSuffix("home") })
    phone.regions.removeValue(forKey: lost)
    startApp()
    XCTAssertNotNil(phone.regions[lost])
    XCTAssertEqual(events(), [])
  }

  func testTheFirstStartAfterAnUpdateReportsNothing() throws {
    startApp()
    try add(many)
    XCTAssertEqual(events(), ["enter home"])
    var state = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    XCTAssertNotNil(state.removeValue(forKey: "leftOut"))
    try JSONSerialization.data(withJSONObject: state).write(to: file)
    // Opened by the user in a geofence left out before.
    phone.latitude = 35.25
    startApp()
    XCTAssertEqual(events(), [])
  }
}
