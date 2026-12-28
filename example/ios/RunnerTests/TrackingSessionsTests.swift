import CoreLocation
import XCTest

@testable import whereabouts_tracking_always

/// The significant location changes as iOS monitors them: once for the whole
/// app, whichever manager starts or stops them.
private final class AppMonitoring {
  var isOn = false
}

private final class SharedManager: CLLocationManager {
  var monitoring: AppMonitoring!

  override var authorizationStatus: CLAuthorizationStatus { .authorizedAlways }
  override func startUpdatingLocation() {}
  override func stopUpdatingLocation() {}
  override func startMonitoring(for region: CLRegion) {}
  override func startMonitoringSignificantLocationChanges() { monitoring.isOn = true }
  override func stopMonitoringSignificantLocationChanges() { monitoring.isOn = false }
}

private var codes: [Int64] = []

private let recordCode: DartPost = { _, object in
  codes.append(object!.load(fromByteOffset: 8, as: Int64.self))
  return 1
}

final class TrackingSessionsTests: XCTestCase {
  private let monitoring = AppMonitoring()
  private let sessions = Sessions()
  private let port = SessionPort(port: 1, post: recordCode)

  override func setUp() {
    codes = []
    sessions.makeManager = { [monitoring] in
      let manager = SharedManager()
      manager.monitoring = monitoring
      return manager
    }
    onThread { Store.shared.setHandles(dispatcher: 5, handler: 6) }
  }

  override func tearDown() {
    onThread { [sessions] in
      sessions.stopAll()
      Store.shared.setHandles(dispatcher: 0, handler: 0)
    }
  }

  private func onThread(_ body: @escaping () -> Void) { BackgroundThread.shared.sync(body) }

  private func start(_ id: Int, engine: Int = 1) {
    let config = TrackingConfig(
      accuracy: 3, distanceFilter: Double(id), activityType: 0, pausesAutomatically: false,
      showsIndicator: false, persistPending: false)
    onThread { [self] in
      sessions.start(key: SessionKey(engine: engine, id: id), config: config, port: port)
    }
  }

  func testTheOtherWatchGoesOnMonitoringWhenOneStops() {
    start(1)
    start(2)
    XCTAssertEqual(codes, [0, 0])
    onThread { [self] in sessions.stop(key: SessionKey(engine: 1, id: 1)) }
    XCTAssertTrue(monitoring.isOn)
    onThread { XCTAssertEqual(Store.shared.active?.distanceFilter, 2) }
    onThread { [self] in sessions.stop(key: SessionKey(engine: 1, id: 2)) }
    XCTAssertFalse(monitoring.isOn)
  }

  func testTheWatchOfAnotherEngineGoesOnMonitoringWhenOneIsGone() {
    start(1, engine: 1)
    start(2, engine: 2)
    onThread { [self] in sessions.detach(engine: 2) }
    XCTAssertTrue(monitoring.isOn)
    onThread { XCTAssertEqual(Store.shared.active?.distanceFilter, 1) }
  }
}
