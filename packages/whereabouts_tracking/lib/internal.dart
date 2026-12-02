/// For whereabouts_tracking_always only: the platform interface that its
/// watches use. Not for apps; it may change in any minor version, and
/// whereabouts_tracking_always depends on the versions it works with.
library;

export 'src/platform.dart'
    show SessionEndCallback, TrackingPlatform, TrackingSession;
export 'src/tracking_api.dart' show createTrackingWatch;
