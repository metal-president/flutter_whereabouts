import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts_geocoding/src/native/engine.dart';
import 'package:whereabouts_geocoding/src/native/native_result.dart';
import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';

const _timeout = Duration(seconds: 10);

void main() {
  test('decodes places with every field', () {
    final places = decodeNativeResult(
      '{"code":0,"places":[{"latitude":35.6812,"longitude":139.7671,'
      '"formattedAddress":"〒100-0005 東京都千代田区丸の内1丁目9",'
      '"name":"東京駅","isoCountryCode":"jp","country":"日本",'
      '"administrativeArea":"東京都","subAdministrativeArea":"x",'
      '"locality":"千代田区","subLocality":"丸の内",'
      '"thoroughfare":"丸の内1丁目","subThoroughfare":"9",'
      '"postalCode":"100-0005"}]}',
      timeout: _timeout,
    );
    expect(places, [
      Place(
        latitude: 35.6812,
        longitude: 139.7671,
        formattedAddress: '〒100-0005 東京都千代田区丸の内1丁目9',
        name: '東京駅',
        isoCountryCode: 'JP',
        country: '日本',
        administrativeArea: '東京都',
        subAdministrativeArea: 'x',
        locality: '千代田区',
        subLocality: '丸の内',
        thoroughfare: '丸の内1丁目',
        subThoroughfare: '9',
        postalCode: '100-0005',
      ),
    ]);
  });

  test('missing, empty and blank parts are null', () {
    final place = decodeNativeResult(
      '{"code":0,"places":[{"latitude":1,"longitude":2,"name":"  ",'
      '"country":"","locality":7}]}',
      timeout: _timeout,
    ).single;
    expect(place, Place(latitude: 1, longitude: 2));
  });

  test('a place without coordinates takes the fallback or is dropped', () {
    const json =
        '{"code":0,"places":[{"name":"a"},{"latitude":95,"longitude":0,'
        '"name":"b"},{"latitude":1,"longitude":2,"name":"c"}]}';
    expect(decodeNativeResult(json, timeout: _timeout), [
      Place(latitude: 1, longitude: 2, name: 'c'),
    ]);
    expect(
      decodeNativeResult(
        json,
        timeout: _timeout,
        fallback: (latitude: 3, longitude: 4),
      ),
      [
        Place(latitude: 3, longitude: 4, name: 'a'),
        Place(latitude: 3, longitude: 4, name: 'b'),
        Place(latitude: 1, longitude: 2, name: 'c'),
      ],
    );
  });

  test('no places is an empty list', () {
    expect(decodeNativeResult('{"code":0,"places":[]}', timeout: _timeout), []);
    expect(decodeNativeResult('{"code":0}', timeout: _timeout), []);
  });

  test('maps the error codes', () {
    expect(
      () => decodeNativeResult('{"code":1}', timeout: _timeout),
      throwsA(
        isA<GeocodingUnavailableException>().having(
          (e) => e.reason,
          'reason',
          GeocodingUnavailableReason.noGeocoder,
        ),
      ),
    );
    expect(
      () => decodeNativeResult('{"code":2}', timeout: _timeout),
      throwsA(isA<GeocodingNetworkException>()),
    );
    expect(
      () => decodeNativeResult(
        '{"code":3,"message":"slow down"}',
        timeout: _timeout,
      ),
      throwsA(
        isA<GeocodingRateLimitException>().having(
          (e) => e.message,
          'message',
          'slow down',
        ),
      ),
    );
    expect(
      () => decodeNativeResult('{"code":4}', timeout: _timeout),
      throwsA(
        isA<GeocodingTimeoutException>().having(
          (e) => e.timeout,
          'timeout',
          _timeout,
        ),
      ),
    );
    expect(
      () => decodeNativeResult(
        '{"code":5,"message":"grpc failed"}',
        timeout: _timeout,
      ),
      throwsA(
        isA<GeocodingFailedException>().having(
          (e) => e.message,
          'message',
          'grpc failed',
        ),
      ),
    );
  });

  test('drops the stale requests of the engine once per isolate', () {
    final detached = <int>[];
    resetStaleRequests();
    dropStaleRequestsOf(3, detached.add);
    dropStaleRequestsOf(3, detached.add);
    expect(detached, [3]);
    resetStaleRequests();
    dropStaleRequestsOf(null, detached.add);
    expect(detached, [3]);
    resetStaleRequests();
  });

  test('limits the values passed to the bridges', () {
    expect(nativeMaxResults(5), 5);
    expect(nativeMaxResults(1 << 40), 0x7fffffff);
    expect(nativeTimeoutMillis(const Duration(seconds: 10)), 10000);
    expect(nativeTimeoutMillis(const Duration(days: 365)), 0x7fffffff);
  });

  test('an unknown code or invalid JSON is a failure', () {
    for (final json in ['{"code":99}', 'not json', '[1]', '{}']) {
      expect(
        () => decodeNativeResult(json, timeout: _timeout),
        throwsA(isA<GeocodingFailedException>()),
        reason: json,
      );
    }
  });
}
