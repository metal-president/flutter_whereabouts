import Flutter

/// Registration entry point required by Flutter, one per engine. Dart calls
/// `WhereaboutsBridge` through the Objective-C runtime (FFI), not a platform
/// channel.
public final class WhereaboutsPlugin: NSObject, FlutterPlugin {
  /// The engine this plugin belongs to (`PlatformDispatcher.engineId` in
  /// Dart).
  private let engine: Int

  private init(engine: Int) {
    self.engine = engine
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    // Keeps the bridge class linked into the app, and hears when the engine
    // goes away.
    _ = WhereaboutsBridge.self
    registrar.publish(WhereaboutsPlugin(engine: Int(registrar.engineIdentifier)))
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    // Pending callbacks would go to a Dart isolate that no longer exists;
    // the requests of other engines go on.
    WhereaboutsBridge.detach(engine)
  }
}
