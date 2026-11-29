import 'platform.dart';

/// Platforms without `dart:ffi` or JavaScript interop have no
/// implementation.
WhereaboutsPlatform createPlatform() => const UnavailablePlatform();
