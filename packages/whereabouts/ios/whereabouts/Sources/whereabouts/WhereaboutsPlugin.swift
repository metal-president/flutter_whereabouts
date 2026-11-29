import Flutter

/// Registration entry point required by Flutter. Dart calls
/// `WhereaboutsBridge` through the Objective-C runtime (FFI), not a platform
/// channel.
public final class WhereaboutsPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    // Keeps the bridge class linked into the app, and hears when the engine
    // goes away.
    _ = WhereaboutsBridge.self
    registrar.publish(WhereaboutsPlugin())
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    // Pending callbacks would go to a Dart isolate that no longer exists.
    WhereaboutsBridge.detach()
  }
}
