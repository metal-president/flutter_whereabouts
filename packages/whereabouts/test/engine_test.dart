import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/src/native/engine.dart';

void main() {
  setUp(resetStaleRequests);

  test('drops the stale requests of the engine once per isolate', () {
    final detached = <int>[];
    dropStaleRequestsOf(7, detached.add);
    dropStaleRequestsOf(7, detached.add);
    expect(detached, [7]);
  });

  test('does nothing in an isolate without an engine', () {
    final detached = <int>[];
    dropStaleRequestsOf(null, detached.add);
    expect(detached, isEmpty);
  });
}
