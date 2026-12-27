import 'dart:async';
import 'dart:collection';

import 'package:meta/meta.dart';
import 'package:whereabouts/whereabouts.dart';

import 'platform.dart';
import 'settings.dart';

/// Sends the events of the running watches with [HandlerScope.allEvents] to
/// the handler, so that the handler gets one record, whatever the number of
/// watches: the events of one watch at a time, its source.
///
/// - The watch that started last is the source, from its first position on
///   that the handler does not have yet. Until then the one before it stays,
///   so that the record has no gap while the new watch waits for a position.
///   When the source ends, the newest of the others takes over. While it is
///   paused or has lost the signal, any other that gets a new position does.
/// - After a change of the source, the record goes on where it was: positions
///   determined up to the newest one given are left out. The system gives a
///   new watch the position it determined last, and a watch with
///   `maxUpdateDelay` gets its positions later than the others.
/// - After a change of the source, the handler is told if the new one is
///   paused or not, and if location services are off or on, where that
///   differs from what it was told last.
///
/// Used in one isolate.
final class HandlerFeed {
  HandlerFeed._(this._platform);

  /// The feed of [platform]: a fake installed by a test has its own.
  static HandlerFeed of(TrackingAlwaysPlatform platform) =>
      _all[platform] ??= HandlerFeed._(platform);

  static final _all = Expando<HandlerFeed>();

  /// How far in the future a position may be dated: the clock of the device
  /// can run behind the time of the positions.
  static const _clockSkew = Duration(minutes: 1);

  /// iOS can deliver a position again dated a moment later.
  static const _repeatGap = Duration(seconds: 1);

  final TrackingAlwaysPlatform _platform;

  /// The current time.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// The running watches, in the order they started.
  final _members = <FeedMember>[];

  FeedMember? _source;

  /// Whether the source changed and has given no position since.
  bool _changed = false;

  /// The newest position given, by its timestamp; of equal ones the last.
  Position? _newest;

  /// What the handler was told last.
  Paused? _paused;
  bool _disabled = false;

  /// What goes to the handler once the feed is up to date: the handler may
  /// run at once, and call `TrackingAlways.stop` or cancel a watch.
  final _out = Queue<LocationEvent>();

  /// Adds a watch that has started. Its events go through
  /// [FeedMember.onEvent], and it leaves with [FeedMember.end].
  FeedMember add() {
    final member = FeedMember._(this);
    _members.add(member);
    _source ??= member;
    return member;
  }

  /// Every watch is about to end: none takes over from another.
  void endAll() {
    _members.clear();
    _source = null;
    _changed = false;
    _newest = null;
    _paused = null;
    _disabled = false;
    _out.clear();
  }

  void _remove(FeedMember member) {
    if (!_members.remove(member)) return;
    if (_members.isEmpty) {
      endAll();
    } else if (identical(member, _source)) {
      _takeOver(
        _newestWhere((m) => m._held != null) ??
            _newestWhere((m) => m._isGoingOn) ??
            _newestWhere((m) => m._hasPosition) ??
            _members.last,
      );
      _send();
    }
  }

  FeedMember? _newestWhere(bool Function(FeedMember member) test) {
    for (final member in _members.reversed) {
      if (test(member)) return member;
    }
    return null;
  }

  void _onEvent(FeedMember member, LocationEvent event) {
    if (!_members.contains(member)) return;
    switch (event) {
      case PositionUpdate():
        member._hasPosition = true;
        member._paused = null;
        member._lost = false;
      case Paused():
        member._paused = event;
      case Resumed():
        member._paused = null;
      case ServiceDisabled():
        member._disabled = true;
      case ServiceEnabled():
        member._disabled = false;
      case SignalLost():
        member._lost = true;
    }
    final source = _source!;
    if (identical(member, source)) {
      _give(event);
    } else if (event is PositionUpdate && !_isGiven(event.position)) {
      member._held = event;
      final mayTakeOver =
          !source._isGoingOn ||
          _changed ||
          _members.indexOf(member) > _members.indexOf(source);
      if (mayTakeOver) _takeOver(member);
    }
    _send();
  }

  /// Makes [member] the source and brings the handler up to date with it.
  void _takeOver(FeedMember member) {
    _source = member;
    _changed = true;
    if (_paused != null && member._paused == null) _give(const Resumed());
    if (_disabled && member._disabled == false) _give(const ServiceEnabled());
    // The position it takes over with, or one that the ended watch did not
    // deliver any more.
    final held = member._held;
    member._held = null;
    if (held != null) _give(held);
    if (member._disabled == true && !_disabled) _give(const ServiceDisabled());
    if (member._paused case final paused? when _paused == null) _give(paused);
  }

  /// Gives [event] of the source to the handler, with the next [_send].
  void _give(LocationEvent event) {
    switch (event) {
      case PositionUpdate(:final position):
        if (_changed && _isGiven(position)) return;
        _changed = false;
        // A watch that started once location services were on again does not
        // report that they are.
        if (_disabled && _source!._disabled == null) {
          _give(const ServiceEnabled());
        }
        final newest = _newest;
        final setBack = newest != null && _isClockSetBack(newest, position);
        if (newest == null ||
            setBack ||
            !position.timestamp.isBefore(newest.timestamp)) {
          _newest = position;
        }
        for (final member in _members) {
          final held = member._held?.position;
          if (held != null &&
              (_isGiven(held) || setBack && _isClockSetBack(held, position))) {
            member._held = null;
          }
        }
        _paused = null;
      case Paused():
        _paused = event;
      case Resumed():
        _paused = null;
      case ServiceDisabled():
        _disabled = true;
      case ServiceEnabled():
        _disabled = false;
      case SignalLost():
        break;
    }
    _out.add(event);
  }

  void _send() {
    while (_out.isNotEmpty) {
      unawaited(_platform.handle(_out.removeFirst()));
    }
  }

  /// Whether [position] of another watch belongs to the part of the record
  /// that the handler has already.
  bool _isGiven(Position position) {
    final newest = _newest;
    if (newest == null) return false;
    final later = position.timestamp.difference(newest.timestamp);
    if (!later.isNegative) {
      return later < _repeatGap && position.coordinates == newest.coordinates;
    }
    return !_isClockSetBack(newest, position);
  }

  /// Whether the clock was set back between [before] and [after]: only
  /// [before] is dated in the future. (With a clock that runs behind the time
  /// of the positions, both are.)
  bool _isClockSetBack(Position before, Position after) {
    final latest = clock().add(_clockSkew);
    return before.timestamp.isAfter(latest) && !after.timestamp.isAfter(latest);
  }
}

/// One watch of a [HandlerFeed].
final class FeedMember {
  FeedMember._(this._feed);

  final HandlerFeed _feed;

  /// Whether it has got a position.
  bool _hasPosition = false;

  /// The last position it got while another watch was the source, if the
  /// handler does not have it.
  PositionUpdate? _held;

  /// Its pause while it lasts.
  Paused? _paused;

  /// Whether it lost the signal and got no position since.
  bool _lost = false;

  /// Whether it reported location services off, or on again; null before.
  bool? _disabled;

  /// Whether positions come, as far as known.
  bool get _isGoingOn => _hasPosition && _paused == null && !_lost;

  /// Handles an event of the watch.
  void onEvent(LocationEvent event) => _feed._onEvent(this, event);

  /// The watch has ended. Can be called more than once.
  void end() => _feed._remove(this);
}
