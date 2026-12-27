import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/src/native/native_always.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

void main() {
  test('decodes a position with every field', () {
    final (
      :seq,
      :event,
      filter: _,
      received: _,
      attempts: _,
      stopped: _,
    ) = decodeEvent(
      '{"seq":3,"lat":35.68,"lng":139.76,"acc":5,"time":1700000000000,'
      '"alt":40.5,"altAcc":3,"msl":2.5,"mslAcc":4,"speed":1.5,"speedAcc":0.5,'
      '"heading":90,"headingAcc":10,"mock":true,"provider":"fused",'
      '"accessory":false,"floor":2}',
    );
    expect(seq, 3);
    final p = (event! as PositionUpdate).position;
    expect(p.latitude, 35.68);
    expect(p.longitude, 139.76);
    expect(p.horizontalAccuracy, 5);
    expect(p.timestamp, DateTime.utc(2023, 11, 14, 22, 13, 20));
    expect(p.ellipsoidalAltitude, 40.5);
    expect(p.ellipsoidalAltitudeAccuracy, 3);
    expect(p.altitudeMsl, 2.5);
    expect(p.altitudeMslAccuracy, 4);
    expect(p.speed, 1.5);
    expect(p.speedAccuracy, 0.5);
    expect(p.heading, 90);
    expect(p.headingAccuracy, 10);
    expect(p.isMocked, isTrue);
    expect(p.provider, 'fused');
    expect(p.isFromAccessory, isFalse);
    expect(p.floor, 2);
  });

  test('a seq that is not a number reads as none', () {
    final (:seq, :event, filter: _, received: _, attempts: _, stopped: _) =
        decodeEvent('{"seq":"1","lat":1,"lng":2,"acc":3,"time":0}');
    expect(seq, isNull);
    expect(event, isA<PositionUpdate>());
  });

  test('missing optional fields are null', () {
    final (:seq, :event, filter: _, received: _, attempts: _, stopped: _) =
        decodeEvent('{"seq":1,"lat":1,"lng":2,"acc":3,"time":0}');
    expect(seq, 1);
    final p = (event! as PositionUpdate).position;
    expect(p.ellipsoidalAltitude, isNull);
    expect(p.speed, isNull);
    expect(p.isMocked, isFalse);
    expect(p.provider, isNull);
  });

  test('a position out of range has no event but keeps its seq', () {
    expect(decodeEvent('{"seq":4,"lat":91,"lng":2,"acc":3,"time":0}'), (
      seq: 4,
      event: null,
      filter: null,
      received: null,
      attempts: null,
      stopped: false,
    ));
    expect(decodeEvent('{"seq":5,"lat":1,"lng":2,"acc":-1,"time":0}'), (
      seq: 5,
      event: null,
      filter: null,
      received: null,
      attempts: null,
      stopped: false,
    ));
    expect(decodeEvent('{"seq":6,"lat":1}'), (
      seq: 6,
      event: null,
      filter: null,
      received: null,
      attempts: null,
      stopped: false,
    ));
  });

  test('decodes changes of location services', () {
    expect(decodeEvent('{"seq":7,"type":"serviceDisabled"}'), (
      seq: 7,
      event: const ServiceDisabled(),
      filter: null,
      received: null,
      attempts: null,
      stopped: false,
    ));
    expect(decodeEvent('{"seq":8,"type":"serviceEnabled"}'), (
      seq: 8,
      event: const ServiceEnabled(),
      filter: null,
      received: null,
      attempts: null,
      stopped: false,
    ));
  });

  test('decodes how the tracking ended', () {
    expect(
      decodeEnd('{"reason":"permissionMissing","time":1700000000000}'),
      TrackingEnd(
        TrackingEndReason.permissionMissing,
        DateTime.utc(2023, 11, 14, 22, 13, 20),
      ),
    );
    expect(decodeEnd(null), isNull);
    expect(decodeEnd('{"reason":"unknown","time":1}'), isNull);
    expect(decodeEnd('{"reason":"stopped"}'), isNull);
    expect(decodeEnd('nope'), isNull);
  });

  test('decodes the failed attempts of an event kept on the device', () {
    int? attempts(String json) => decodeEvent(json).attempts;
    const position = '"seq":1,"lat":1,"lng":2,"acc":3,"time":0';
    expect(attempts('{$position}'), isNull);
    expect(attempts('{$position,"attempts":0}'), 0);
    expect(attempts('{$position,"attempts":2}'), 2);
    expect(attempts('{$position,"attempts":-2}'), 0);
    expect(attempts('{$position,"attempts":"2"}'), isNull);
    expect(attempts('{"seq":1,"type":"serviceDisabled","attempts":1}'), 1);
  });

  test('decodes that the tracking was stopped', () {
    final message = decodeEvent('{"type":"stopped","seq":7}');
    expect(message.stopped, isTrue);
    expect(message.seq, 7);
    expect(message.event, isNull);
  });

  test('decodes the filter of a position', () {
    final (
      :seq,
      :event,
      :filter,
      :received,
      attempts: _,
      stopped: _,
    ) = decodeEvent(
      '{"seq":9,"lat":1,"lng":2,"acc":3,"time":0,'
      '"filter":{"maxAccuracy":50,"maxAge":30000000,"maxSpeed":70.5},'
      '"received":1700000000000}',
    );
    expect(seq, 9);
    expect(received, DateTime.utc(2023, 11, 14, 22, 13, 20));
    expect(event, isA<PositionUpdate>());
    expect(
      filter,
      const PositionFilter(
        maxAccuracy: 50,
        maxAge: Duration(seconds: 30),
        maxSpeed: 70.5,
      ),
    );
    expect(
      decodeEvent(
        '{"seq":10,"lat":1,"lng":2,"acc":3,"time":0,'
        '"filter":{"maxSpeed":20}}',
      ).filter,
      const PositionFilter(maxSpeed: 20),
    );
    // Values out of range are left out; nothing left is no filter.
    expect(
      decodeEvent(
        '{"seq":11,"lat":1,"lng":2,"acc":3,"time":0,'
        '"filter":{"maxAccuracy":0,"maxAge":-1,"maxSpeed":"fast"}}',
      ).filter,
      isNull,
    );
    expect(
      decodeEvent('{"seq":12,"lat":1,"lng":2,"acc":3,"time":0}').filter,
      isNull,
    );
  });

  test('malformed messages are ignored', () {
    expect(decodeEvent('not json'), (
      seq: null,
      event: null,
      filter: null,
      received: null,
      attempts: null,
      stopped: false,
    ));
    expect(decodeEvent('[1,2]'), (
      seq: null,
      event: null,
      filter: null,
      received: null,
      attempts: null,
      stopped: false,
    ));
  });
}
