import 'dart:ui' show PlatformDispatcher;

/// The engine of this isolate, which the bridges use to end only this
/// engine's requests when it goes away; -1 when unknown.
int currentEngineId() => PlatformDispatcher.instance.engineId ?? -1;
