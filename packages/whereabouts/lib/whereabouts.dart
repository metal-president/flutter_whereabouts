/// Location for Flutter apps on iOS and Android.
///
/// ```dart
/// import 'package:whereabouts/whereabouts.dart';
///
/// try {
///   final position = await Whereabouts.current();
///   print('${position.latitude}, ${position.longitude}');
/// } on WhereaboutsException catch (e) {
///   print(e);
/// }
/// ```
library;

export 'src/accuracy.dart';
export 'src/events.dart';
export 'src/exceptions.dart';
export 'src/position.dart';
export 'src/position_filter.dart' show PositionFilter;
export 'src/settings.dart';
export 'src/whereabouts_api.dart';
