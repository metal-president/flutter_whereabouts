import Flutter
import UIKit

#if canImport(whereabouts_geofence_launch)
  import whereabouts_geofence_launch
#endif

/// Registration entry point required by Flutter, one per engine. Dart calls
/// `WhereaboutsGeofenceBridge` through the Objective-C runtime (FFI), not a
/// platform channel.
///
/// The plugin also runs the background isolate for events that come while no
/// app isolate receives them.
@objc(WhereaboutsGeofencePlugin)
public final class WhereaboutsGeofencePlugin: NSObject, FlutterPlugin {
  /// Registers plugins with the background engine.
  public typealias PluginRegistrantCallback = (FlutterPluginRegistry) -> Void

  private static var registrantCallback: PluginRegistrantCallback?
  private static var engine: FlutterEngine?
  private static var task = UIBackgroundTaskIdentifier.invalid

  /// Sets the function that registers plugins with the engine of the
  /// background isolate, for handlers that use plugins with platform
  /// channels. Call it in `application(_:didFinishLaunchingWithOptions:)`:
  ///
  /// ```swift
  /// WhereaboutsGeofencePlugin.setPluginRegistrantCallback { registry in
  ///   GeneratedPluginRegistrant.register(with: registry)
  /// }
  /// ```
  @objc public static func setPluginRegistrantCallback(
    _ callback: @escaping PluginRegistrantCallback
  ) {
    registrantCallback = callback
  }

  /// The engine this plugin belongs to (`PlatformDispatcher.engineId` in
  /// Dart).
  private let engineId: Int

  private init(engineId: Int) {
    self.engineId = engineId
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if canImport(whereabouts_geofence_launch)
      // Keeps the launch observer linked into the app.
      _ = WhereaboutsGeofenceLaunch.self
    #endif
    installHooks()
    registrar.publish(WhereaboutsGeofencePlugin(engineId: Int(registrar.engineIdentifier)))
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    // Events sent to this engine's isolate go to another receiver.
    WhereaboutsGeofenceBridge.detach(engineId)
  }

  /// Called by the launch observer when the app has finished launching,
  /// before any engine may exist (a launch in the background for a region
  /// event starts no engine).
  @objc public static func applicationDidLaunch() {
    installHooks()
    WhereaboutsGeofenceBridge.launch(UIApplication.shared.applicationState == .background)
  }

  private static func installHooks() {
    WhereaboutsGeofenceBridge.startBackground = startBackground
    WhereaboutsGeofenceBridge.stopBackground = stopBackground
  }

  /// Starts a headless engine running the Dart dispatcher. Main thread.
  private static func startBackground(_ dispatcher: Int64) -> Bool {
    if engine != nil { return true }
    var found = FlutterCallbackCache.lookupCallbackInformation(dispatcher)
    if found == nil {
      // Flutter reads its file of the callbacks only when the app launches. It
      // could not then if that was before the first unlock after a restart of
      // the device. A delegate of our own, without plugins, only reads it
      // again, if no callback is known yet.
      _ = FlutterPluginAppLifeCycleDelegate().application(
        UIApplication.shared, willFinishLaunchingWithOptions: [:])
      found = FlutterCallbackCache.lookupCallbackInformation(dispatcher)
    }
    guard let info = found else { return false }
    task = UIApplication.shared.beginBackgroundTask(withName: "whereabouts_geofence") {
      stopBackground()
    }
    let headless = FlutterEngine(
      name: "whereabouts_geofence", project: nil, allowHeadlessExecution: true)
    guard headless.run(withEntrypoint: info.callbackName, libraryURI: info.callbackLibraryPath)
    else {
      endTask()
      return false
    }
    registrantCallback?(headless)
    engine = headless
    return true
  }

  /// Ends the headless engine. Main thread.
  private static func stopBackground() {
    if let headless = engine {
      engine = nil
      headless.destroyContext()
    }
    endTask()
  }

  private static func endTask() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}
