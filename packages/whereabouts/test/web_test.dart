@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/src/web/web_platform.dart';
import 'package:whereabouts/whereabouts.dart';

void main() {
  const timeout = Duration(seconds: 15);

  test('maps GeolocationPositionError codes', () {
    expect(
      errorFromWeb(1, 'User denied Geolocation', timeout),
      isA<PermissionMissingException>().having(
        (e) => e.message,
        'message',
        'User denied Geolocation',
      ),
    );
    expect(
      errorFromWeb(2, '', timeout),
      isA<UnavailableException>().having(
        (e) => e.reason,
        'reason',
        UnavailableReason.noProvider,
      ),
    );
    expect(
      errorFromWeb(3, 'Timeout expired', timeout),
      isA<LocationTimeoutException>().having(
        (e) => e.timeout,
        'timeout',
        timeout,
      ),
    );
  });

  test('lastKnown is unavailable on the web', () async {
    await expectLater(
      const WebWhereaboutsPlatform().lastKnown(),
      throwsA(isA<UnavailableException>()),
    );
  });
}
