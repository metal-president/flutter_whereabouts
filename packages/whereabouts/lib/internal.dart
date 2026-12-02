/// For the packages built on whereabouts only: the position filter of
/// `WatchSettings.filter`, for positions that do not come through a
/// `LocationWatch`. Not for apps; it may change with a new minor version
/// (such as 0.4.0), and those packages depend on the versions they work
/// with.
library;

export 'src/position_filter.dart' show PositionFilterState;
