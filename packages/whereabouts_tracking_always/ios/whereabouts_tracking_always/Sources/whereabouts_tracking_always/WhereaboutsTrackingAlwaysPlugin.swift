import Flutter
import UIKit

#if canImport(whereabouts_tracking_always_launch)
  import whereabouts_tracking_always_launch
#endif

/// Registration entry point required by Flutter, one per engine. Dart calls
/// `WhereaboutsTrackingAlwaysBridge` through the Objective-C runtime (FFI), not
/// a platform channel.
///
/// The plugin also runs the background isolate for the positions of the
/// tracking after the app has ended, while no app isolate receives them.
@objc(WhereaboutsTrackingAlwaysPlugin)
public final class WhereaboutsTrackingAlwaysPlugin: NSObject, FlutterPlugin {
  /// Registers plugins with the background engine.
  public typealias PluginRegistrantCallback = (FlutterPluginRegistry) -> Void

  private static var registrantCallback: PluginRegistrantCallback?
  private static var engine: FlutterEngine?

  /// Sets the function that registers plugins with the engine of the
  /// background isolate, for handlers that use plugins with platform
  /// channels. Call it in `application(_:didFinishLaunchingWithOptions:)`:
  ///
  /// ```swift
  /// WhereaboutsTrackingAlwaysPlugin.setPluginRegistrantCallback { registry in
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
    #if canImport(whereabouts_tracking_always_launch)
      // Keeps the launch observer linked into the app.
      _ = WhereaboutsTrackingAlwaysLaunch.self
    #endif
    // Keeps the bridge class linked into the app.
    _ = WhereaboutsTrackingAlwaysBridge.self
    installHooks()
    registrar.publish(WhereaboutsTrackingAlwaysPlugin(engineId: Int(registrar.engineIdentifier)))
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    // The sessions and receivers of an isolate that no longer exists end
    // (the tracking goes on without it); those of other engines go on.
    WhereaboutsTrackingAlwaysBridge.detach(engineId)
  }

  /// Called by the launch observer when the app has finished launching,
  /// before any engine may exist (a launch in the background for a location
  /// event starts no engine).
  @objc public static func applicationDidLaunch() {
    installHooks()
    WhereaboutsTrackingAlwaysBridge.launch()
  }

  private static func installHooks() {
    WhereaboutsTrackingAlwaysBridge.startBackground = startBackground
    WhereaboutsTrackingAlwaysBridge.stopBackground = stopBackground
  }

  /// Starts a headless engine running the Dart dispatcher. Main thread.
  private static func startBackground(_ dispatcher: Int64) -> Bool {
    if engine != nil { return true }
    var found = FlutterCallbackCache.lookupCallbackInformation(dispatcher)
    if found == nil {
      // Flutter reads its file of the callbacks only when the app launches. It
      // could not then if that was before the first unlock after a restart of
      // the device. A delegate of our own, without plugins, only reads it
      // again.
      _ = FlutterPluginAppLifeCycleDelegate().application(
        UIApplication.shared, willFinishLaunchingWithOptions: [:])
      found = FlutterCallbackCache.lookupCallbackInformation(dispatcher)
    }
    guard let info = found else { return false }
    let headless = FlutterEngine(
      name: "whereabouts_tracking_always", project: nil, allowHeadlessExecution: true)
    guard headless.run(withEntrypoint: info.callbackName, libraryURI: info.callbackLibraryPath)
    else { return false }
    registrantCallback?(headless)
    engine = headless
    return true
  }

  /// Ends the headless engine. Main thread.
  private static func stopBackground() {
    guard let headless = engine else { return }
    engine = nil
    headless.destroyContext()
  }
}
