import Flutter

/// Registration entry point required by Flutter, one per engine. Dart calls
/// `WhereaboutsTrackingBridge` through the Objective-C runtime (FFI), not a
/// platform channel.
public final class WhereaboutsTrackingPlugin: NSObject, FlutterPlugin {
  /// The engine this plugin belongs to (`PlatformDispatcher.engineId` in
  /// Dart).
  private let engine: Int

  private init(engine: Int) {
    self.engine = engine
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    // Keeps the bridge class linked into the app, and hears when the engine
    // goes away.
    _ = WhereaboutsTrackingBridge.self
    registrar.publish(WhereaboutsTrackingPlugin(engine: Int(registrar.engineIdentifier)))
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    // The sessions of an isolate that no longer exists end; those of other
    // engines go on.
    WhereaboutsTrackingBridge.detach(engine)
  }
}
