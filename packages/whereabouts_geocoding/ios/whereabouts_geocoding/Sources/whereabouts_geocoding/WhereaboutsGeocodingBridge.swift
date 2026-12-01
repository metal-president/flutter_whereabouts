import Contacts
import CoreLocation
import Foundation
import MapKit
import Network

/// `Dart_PostCObject` (`NativeApi.postCObject` in Dart): posts a message to a
/// Dart port from any thread. A post to a closed port is dropped, so a result
/// for an isolate that is gone (after a hot restart) never reaches it.
public typealias DartPost = @convention(c) (Int64, UnsafeMutableRawPointer?) -> Int8

/// Bytes allocated for a `Dart_CObject`: more than the struct takes on a
/// 64-bit platform.
let dartCObjectSize = 64

/// Result codes of a geocoding result.
enum ResultCode: Int {
  case places = 0
  case network = 2
  case rateLimit = 3
  case timeout = 4
  case failed = 5
}

/// Where a result goes: a Dart port. Each message is the UTF-8 bytes of a
/// JSON object: `code` (`ResultCode`), `places` for code 0 and an optional
/// `message`.
struct GeocodingCallback {
  let port: Int64
  let post: DartPost

  func send(_ code: ResultCode, places: [[String: Any]] = [], message: String? = nil) {
    var object: [String: Any] = ["code": code.rawValue]
    if code == .places { object["places"] = places }
    if let message { object["message"] = message }
    // JSONSerialization raises an Objective-C exception (which Swift cannot
    // catch) for values it cannot encode, so check first.
    let data =
      JSONSerialization.isValidJSONObject(object)
      ? (try? JSONSerialization.data(withJSONObject: object)) : nil
    let bytesToSend =
      data ?? Data(#"{"code":5,"message":"The result could not be encoded."}"#.utf8)
    var bytes = [UInt8](bytesToSend)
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

/// Geocoding, called from Dart through FFIgen bindings.
///
/// Every call ends with exactly one result, posted to the port it names from
/// any thread. Requests run one at a time, in order, because Apple limits how
/// many geocoding requests an app may send in a short time. iOS 26 and later
/// use MapKit (`MKReverseGeocodingRequest`, `MKGeocodingRequest`); earlier
/// versions use `CLGeocoder`. No location permission is needed.
@objc(WhereaboutsGeocodingBridge)
public final class WhereaboutsGeocodingBridge: NSObject {
  /// Finds the addresses at a coordinate.
  ///
  /// - Parameters:
  ///   - locale: a BCP 47 language tag, or nil for the device's language.
  ///   - maxResults: at most this many places are sent.
  ///   - timeoutMillis: when to give up with code 4, counted from this call
  ///     (time spent waiting for earlier requests included).
  ///   - engine: the engine of the calling isolate
  ///     (`PlatformDispatcher.engineId`), or -1.
  @objc public static func reverse(
    _ latitude: Double, longitude: Double, locale: String?, maxResults: Int,
    timeoutMillis: Int, engine: Int, port: Int64, post: DartPost
  ) {
    let done = GeocodingCallback(port: port, post: post)
    let location = CLLocation(latitude: latitude, longitude: longitude)
    let preferred = locale.map { Locale(identifier: $0) }
    GeocodingQueue.shared.add(timeoutMillis: timeoutMillis, engine: engine, done: done) {
      finish in
      Geocoder.reverse(location, locale: preferred, maxResults: maxResults, finish: finish)
    }
  }

  /// Finds the places that match an address or a place name.
  ///
  /// - Parameters: as for `reverse`.
  @objc public static func forward(
    _ address: String, locale: String?, maxResults: Int, timeoutMillis: Int, engine: Int,
    port: Int64, post: DartPost
  ) {
    let done = GeocodingCallback(port: port, post: post)
    let preferred = locale.map { Locale(identifier: $0) }
    GeocodingQueue.shared.add(timeoutMillis: timeoutMillis, engine: engine, done: done) {
      finish in
      Geocoder.forward(address, locale: preferred, maxResults: maxResults, finish: finish)
    }
  }

  /// Drops the requests of [engine] without sending their results: the
  /// isolate that would receive them is gone (the engine went away, or a hot
  /// restart replaced the isolate). A waiting request is removed and a
  /// running one is cancelled, so they no longer hold up other requests.
  /// Requests of other engines, and of an unknown engine (-1), go on.
  @objc public static func detach(_ engine: Int) {
    if Thread.isMainThread {
      GeocodingQueue.shared.drop(engine: engine)
    } else {
      DispatchQueue.main.async { GeocodingQueue.shared.drop(engine: engine) }
    }
  }
}

/// How a running request ends: with places or an error. Called once, on the
/// main thread.
typealias Finish = (_ code: ResultCode, _ places: [[String: Any]], _ message: String?) -> Void

/// A started geocoding request that can be cancelled.
protocol Cancellable {
  func cancel()
}

/// Runs the requests one at a time, on the main thread (where the geocoders
/// call back). Each request has a timer from the moment it is added: when it
/// fires, a waiting request is dropped and a running one is cancelled, and
/// the request ends with code 4.
final class GeocodingQueue {
  static let shared = GeocodingQueue()

  private final class Job {
    let engine: Int
    let done: GeocodingCallback
    let start: (@escaping Finish) -> Cancellable?
    var running: Cancellable?
    var timer: DispatchWorkItem?
    var finished = false

    init(
      engine: Int, done: GeocodingCallback,
      start: @escaping (@escaping Finish) -> Cancellable?
    ) {
      self.engine = engine
      self.done = done
      self.start = start
    }
  }

  private var waiting: [Job] = []
  private var current: Job?

  func add(
    timeoutMillis: Int, engine: Int, done: GeocodingCallback,
    start: @escaping (@escaping Finish) -> Cancellable?
  ) {
    let job = Job(engine: engine, done: done, start: start)
    // Cancelled when the job ends, so that a finished job is not kept until
    // its timeout.
    let timer = DispatchWorkItem { [weak job] in
      if let job { GeocodingQueue.shared.timeOut(job) }
    }
    job.timer = timer
    DispatchQueue.main.async {
      self.waiting.append(job)
      DispatchQueue.main.asyncAfter(
        deadline: .now() + .milliseconds(max(timeoutMillis, 0)), execute: timer)
      self.next()
    }
  }

  private func next() {
    guard current == nil, !waiting.isEmpty else { return }
    let job = waiting.removeFirst()
    current = job
    job.running = job.start { [weak self] code, places, message in
      self?.end(job, code, places, message)
    }
  }

  private func timeOut(_ job: Job) {
    // Ended first, so that a completion the geocoder calls while it is being
    // cancelled (with a cancellation error) is ignored.
    let running = job.running
    end(job, .timeout, [], nil)
    running?.cancel()
  }

  /// Drops the jobs of [engine] without sending their results.
  func drop(engine: Int) {
    guard engine != -1 else { return }
    for job in waiting where job.engine == engine {
      finish(job)
    }
    if let job = current, job.engine == engine {
      let running = job.running
      finish(job)
      running?.cancel()
    }
  }

  private func end(_ job: Job, _ code: ResultCode, _ places: [[String: Any]], _ message: String?) {
    guard !job.finished else { return }
    job.done.send(code, places: places, message: message)
    finish(job)
  }

  /// Marks [job] finished, without sending anything, and starts the next
  /// job if it was the running one.
  private func finish(_ job: Job) {
    guard !job.finished else { return }
    job.finished = true
    job.running = nil
    job.timer?.cancel()
    job.timer = nil
    waiting.removeAll { $0 === job }
    if current === job {
      current = nil
      next()
    }
  }
}

/// Whether the device has a usable network path, followed with
/// `NWPathMonitor` (no permission needed). Tells a rate limit from a network
/// error where the geocoder reports both the same way.
final class NetworkState {
  static let shared = NetworkState()

  private let monitor = NWPathMonitor()
  private let lock = NSLock()
  /// Nil until the monitor reports the first path.
  private var satisfied: Bool?

  private init() {
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self else { return }
      self.lock.lock()
      self.satisfied = path.status == .satisfied
      self.lock.unlock()
    }
    monitor.start(queue: DispatchQueue(label: "whereabouts_geocoding.network"))
  }

  /// Starts following the network, so that its state is known by the time a
  /// request fails.
  func prepare() {}

  /// Whether the device is known to be online. False while the state is not
  /// known yet, so that an early failure counts as a network error.
  var isOnline: Bool {
    lock.lock()
    defer { lock.unlock() }
    return satisfied == true
  }
}

/// The geocoders of each iOS version.
enum Geocoder {
  static func reverse(
    _ location: CLLocation, locale: Locale?, maxResults: Int, finish: @escaping Finish
  ) -> Cancellable? {
    NetworkState.shared.prepare()
    if #available(iOS 26.0, *) {
      guard let request = MKReverseGeocodingRequest(location: location) else {
        finish(.failed, [], "The coordinates cannot be geocoded.")
        return nil
      }
      request.preferredLocale = locale
      request.getMapItems { items, error in
        mapKitResult(items, error, maxResults: maxResults, finish: finish)
      }
      return request
    }
    let geocoder = CLGeocoder()
    geocoder.reverseGeocodeLocation(location, preferredLocale: locale) { placemarks, error in
      coreLocationResult(placemarks, error, maxResults: maxResults, finish: finish)
    }
    return geocoder
  }

  static func forward(
    _ address: String, locale: Locale?, maxResults: Int, finish: @escaping Finish
  ) -> Cancellable? {
    NetworkState.shared.prepare()
    if #available(iOS 26.0, *) {
      guard let request = MKGeocodingRequest(addressString: address) else {
        finish(.failed, [], "The address cannot be geocoded.")
        return nil
      }
      request.preferredLocale = locale
      request.getMapItems { items, error in
        mapKitResult(items, error, maxResults: maxResults, finish: finish)
      }
      return request
    }
    let geocoder = CLGeocoder()
    geocoder.geocodeAddressString(address, in: nil, preferredLocale: locale) {
      placemarks, error in
      coreLocationResult(placemarks, error, maxResults: maxResults, finish: finish)
    }
    return geocoder
  }

  // MARK: Core Location (before iOS 26)

  static func coreLocationResult(
    _ placemarks: [CLPlacemark]?, _ error: Error?, maxResults: Int, finish: Finish
  ) {
    if let placemarks, !placemarks.isEmpty {
      finish(.places, placemarks.prefix(maxResults).map { encode($0) }, nil)
      return
    }
    guard let error else {
      finish(.places, [], nil)
      return
    }
    let nsError = error as NSError
    guard nsError.domain == kCLErrorDomain else {
      finish(.failed, [], error.localizedDescription)
      return
    }
    switch CLError.Code(rawValue: nsError.code) {
    case .geocodeFoundNoResult, .geocodeFoundPartialResult:
      finish(.places, [], nil)
    case .network:
      // Core Location reports a rate limit as a network error too.
      if NetworkState.shared.isOnline {
        finish(.rateLimit, [], "Core Location error \(nsError.code) while online.")
      } else {
        finish(.network, [], nil)
      }
    case .geocodeCanceled:
      finish(.timeout, [], nil)
    default:
      finish(.failed, [], "Core Location error \(nsError.code).")
    }
  }

  // MARK: MapKit (iOS 26 and later)

  @available(iOS 26.0, *)
  static func mapKitResult(
    _ items: [MKMapItem]?, _ error: Error?, maxResults: Int, finish: Finish
  ) {
    if let items, !items.isEmpty {
      finish(.places, items.prefix(maxResults).map { encode($0) }, nil)
      return
    }
    guard let error else {
      finish(.places, [], nil)
      return
    }
    let nsError = error as NSError
    if nsError.domain == NSURLErrorDomain {
      finish(.network, [], error.localizedDescription)
      return
    }
    guard nsError.domain == MKErrorDomain else {
      finish(.failed, [], error.localizedDescription)
      return
    }
    switch MKError.Code(rawValue: UInt(nsError.code)) {
    case .placemarkNotFound:
      finish(.places, [], nil)
    case .loadingThrottled:
      finish(.rateLimit, [], nil)
    case .serverFailure where !NetworkState.shared.isOnline:
      finish(.network, [], nil)
    default:
      finish(.failed, [], "MapKit error \(nsError.code): \(error.localizedDescription)")
    }
  }

  @available(iOS 26.0, *)
  static func encode(_ item: MKMapItem) -> [String: Any] {
    // MapKit gives the address parts other than the country and the city
    // only through the placemark, which iOS 26 deprecates but still provides.
    var place = parts(of: item.placemark)
    put(item.location, into: &place)
    if let name = item.name { place["name"] = name }
    if let representations = item.addressRepresentations {
      if let full = representations.fullAddress(includingRegion: true, singleLine: true) {
        place["formattedAddress"] = full
      }
      if let city = representations.cityName { place["locality"] = city }
      if let region = representations.regionName { place["country"] = region }
    }
    if place["formattedAddress"] == nil, let full = item.address?.fullAddress {
      place["formattedAddress"] = singleLine(full)
    }
    return place
  }

  static func encode(_ placemark: CLPlacemark) -> [String: Any] {
    var place = parts(of: placemark)
    if let location = placemark.location { put(location, into: &place) }
    if let postal = placemark.postalAddress {
      let text = CNPostalAddressFormatter.string(from: postal, style: .mailingAddress)
      if !text.isEmpty { place["formattedAddress"] = singleLine(text) }
    }
    return place
  }

  static func parts(of placemark: CLPlacemark) -> [String: Any] {
    var place: [String: Any] = [:]
    let fields: [(String, String?)] = [
      ("name", placemark.name),
      ("isoCountryCode", placemark.isoCountryCode),
      ("country", placemark.country),
      ("administrativeArea", placemark.administrativeArea),
      ("subAdministrativeArea", placemark.subAdministrativeArea),
      ("locality", placemark.locality),
      ("subLocality", placemark.subLocality),
      ("thoroughfare", placemark.thoroughfare),
      ("subThoroughfare", placemark.subThoroughfare),
      ("postalCode", placemark.postalCode),
    ]
    for (key, value) in fields {
      if let value, !value.isEmpty { place[key] = value }
    }
    return place
  }

  /// Stores the coordinates of [location] when they are finite (JSON has no
  /// NaN or infinity); Dart drops a place without them, or uses the
  /// coordinates asked for.
  static func put(_ location: CLLocation, into place: inout [String: Any]) {
    let coordinate = location.coordinate
    guard coordinate.latitude.isFinite, coordinate.longitude.isFinite else { return }
    place["latitude"] = coordinate.latitude
    place["longitude"] = coordinate.longitude
  }

  /// Joins the lines of a multi-line address with ", ".
  static func singleLine(_ text: String) -> String {
    text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .joined(separator: ", ")
  }
}

extension CLGeocoder: Cancellable {
  func cancel() { cancelGeocode() }
}

@available(iOS 26.0, *)
extension MKReverseGeocodingRequest: Cancellable {}

@available(iOS 26.0, *)
extension MKGeocodingRequest: Cancellable {}
