import 'dart:ui' show PlatformDispatcher;

import 'package:meta/meta.dart';

/// The engine of this isolate, which the bridges use to drop only this
/// engine's receivers and requests when it goes away; -1 when unknown (an
/// isolate without an engine).
int currentEngineId() => PlatformDispatcher.instance.engineId ?? -1;

bool _staleDropped = false;

/// Calls [detach] with this isolate's engine the first time it is called in
/// this isolate, before the first request.
///
/// A hot restart starts a new isolate on the same engine without ending the
/// receivers and requests of the old one: the bridges would keep sending
/// events to an isolate that no longer exists, and those events would not
/// reach the new one. Does nothing in an isolate without an engine.
void dropStaleRequests(void Function(int engine) detach) =>
    dropStaleRequestsOf(PlatformDispatcher.instance.engineId, detach);

/// [dropStaleRequests] for the engine [engine].
@visibleForTesting
void dropStaleRequestsOf(int? engine, void Function(int engine) detach) {
  if (_staleDropped) return;
  _staleDropped = true;
  if (engine != null) detach(engine);
}

/// Lets [dropStaleRequestsOf] run again.
@visibleForTesting
void resetStaleRequests() => _staleDropped = false;
