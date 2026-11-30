import CoreLocation
import Foundation
import XCTest

/// The `Dart_PostCObject` signature that `WhereaboutsBridge` posts results
/// with (see WhereaboutsBridge.swift).
private typealias Post = @convention(c) (Int64, UnsafeMutableRawPointer?) -> Int8

/// What was posted: the result codes, and whether every message was a
/// `Dart_CObject` holding 15 Float64 values. A C function cannot capture
/// context, so it writes here.
private let lock = NSLock()
private var received: [Int] = []
private var wellFormed = true

private let recordResult: Post = { _, object in
  guard let object else { return 0 }
  let type = object.load(as: Int32.self)
  let dataType = object.load(fromByteOffset: 8, as: Int32.self)
  let length = object.load(fromByteOffset: 16, as: Int.self)
  let values = object.load(fromByteOffset: 24, as: UnsafeRawPointer?.self)
  lock.lock()
  // Dart_CObject_kTypedData (7) of Dart_TypedData_kFloat64 (11).
  if type != 7 || dataType != 11 || length != 15 || values == nil { wellFormed = false }
  if let values { received.append(Int(values.load(as: Double.self))) }
  lock.unlock()
  return 1
}

/// Any port number: the posts are recorded, not delivered.
private let port: Int64 = 1

/// Calls the plugin's bridge through the Objective-C runtime, so the test
/// target needs no build dependency on the plugin.
final class WhereaboutsBridgeTests: XCTestCase {
  private var bridge: AnyClass!

  override func setUpWithError() throws {
    bridge = try XCTUnwrap(NSClassFromString("WhereaboutsBridge"))
    lock.lock()
    received = []
    wellFormed = true
    lock.unlock()
  }

  override func tearDown() {
    lock.lock()
    XCTAssertTrue(wellFormed, "every result is 15 Float64 values")
    lock.unlock()
  }

  private func codes(after seconds: Double) -> [Int] {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
      RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    lock.lock()
    defer { lock.unlock() }
    return received
  }

  func testLastKnownReportsExactlyOnce() throws {
    let selector = NSSelectorFromString("lastKnown:post:")
    typealias Method = @convention(c) (AnyClass, Selector, Int64, Post) -> Void
    let imp = try XCTUnwrap(class_getMethodImplementation(object_getClass(bridge), selector))
    unsafeBitCast(imp, to: Method.self)(bridge, selector, port, recordResult)

    let result = codes(after: 3)
    XCTAssertEqual(result.count, 1)
    // A position, no permission or no position known.
    XCTAssertTrue([0, 1, 6].contains(result.first ?? -1), "code \(result)")
  }

  private func current(timeoutMillis: Int, engine: Int) throws {
    let selector = NSSelectorFromString("current:timeoutMillis:engine:port:post:")
    typealias Method = @convention(c) (AnyClass, Selector, Int, Int, Int, Int64, Post) -> Void
    let imp = try XCTUnwrap(class_getMethodImplementation(object_getClass(bridge), selector))
    unsafeBitCast(imp, to: Method.self)(
      bridge, selector, 4, timeoutMillis, engine, port, recordResult)
  }

  func testThePermissionCheckFollowsTheLiveAuthorization() throws {
    // The bridge reads the authorization on every call; its answer matches
    // the live state, call after call.
    let authorized: Bool
    switch CLLocationManager().authorizationStatus {
    case .notDetermined, .denied, .restricted: authorized = false
    default: authorized = true
    }
    let selector = NSSelectorFromString("lastKnown:post:")
    typealias Method = @convention(c) (AnyClass, Selector, Int64, Post) -> Void
    let imp = try XCTUnwrap(class_getMethodImplementation(object_getClass(bridge), selector))
    for _ in 0..<3 {
      unsafeBitCast(imp, to: Method.self)(bridge, selector, port, recordResult)
    }
    let result = codes(after: 2)
    XCTAssertEqual(result.count, 3)
    for code in result {
      // 1 is "no permission"; 0 a position, 6 none known.
      XCTAssertEqual(code == 1, !authorized, "codes \(result), authorized \(authorized)")
    }
  }

  func testCurrentReportsExactlyOnceWithinItsTimeout() throws {
    try current(timeoutMillis: 1000, engine: 1)

    // The native timer ends the request after 1 second at the latest.
    let result = codes(after: 2.5)
    XCTAssertEqual(result.count, 1)
    // A position, no permission, services off or no fix in time.
    XCTAssertTrue([0, 1, 2, 3].contains(result.first ?? -1), "code \(result)")
  }

  func testDetachDropsOnlyThatEnginesRequests() throws {
    // Granted permission is needed for requests to stay pending; without it
    // both end at once, and there is nothing to drop.
    try current(timeoutMillis: 1000, engine: 41)
    try current(timeoutMillis: 1000, engine: 42)
    let detach = NSSelectorFromString("detach:")
    typealias Detach = @convention(c) (AnyClass, Selector, Int) -> Void
    let imp = try XCTUnwrap(class_getMethodImplementation(object_getClass(bridge), detach))
    unsafeBitCast(imp, to: Detach.self)(bridge, detach, 41)

    let result = codes(after: 2.5)
    // Engine 42's request always ends; engine 41's ends only if it ended
    // before the detach (for example without permission).
    XCTAssertTrue(result.count == 1 || result.count == 2, "codes \(result)")
  }
}
