import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';

/// Runs for the events of a watch of whereabouts_tracking_always (all of them
/// by default), also after the app has ended. Set in `main`.
@pragma('vm:entry-point')
void onBackgroundLocation(LocationEvent event) {
  debugPrint('background handler: $event');
}

/// A watch that goes on in the background: with whereabouts_tracking, or
/// with whereabouts_tracking_always when it should go on after the app has
/// ended. Start it while the app is in the foreground; on Android a
/// notification shows while it runs.
class BackgroundSection extends StatefulWidget {
  const BackgroundSection({super.key});

  @override
  State<BackgroundSection> createState() => _BackgroundSectionState();
}

class _BackgroundSectionState extends State<BackgroundSection> {
  TrackingWatch? _watch;
  StreamSubscription<LocationEvent>? _subscription;
  int _positions = 0;
  bool _always = false;
  bool _runningElsewhere = false;
  final List<String> _events = [];

  @override
  void initState() {
    super.initState();
    // Tracking that went on after the app ended.
    TrackingAlways.isRunning().then((running) {
      if (mounted && running && _watch == null) {
        setState(() => _runningElsewhere = true);
      }
    });
  }

  void _start() {
    if (_watch != null) return;
    const settings = WatchSettings(distanceFilter: 10);
    final tracking = TrackingSettings(
      android: AndroidTrackingSettings(notification: _notification()),
    );
    final watch = _always
        ? TrackingAlways.watch(settings, tracking)
        : Tracking.watch(settings, tracking);
    setState(() {
      _watch = watch;
      // A watch of whereabouts_tracking runs beside the tracking that went
      // on; one of whereabouts_tracking_always takes it over.
      if (_always) _runningElsewhere = false;
      _positions = 0;
      _events.clear();
    });
    _subscription = watch.events.listen(
      (event) {
        // Printed also while the app is in the background.
        debugPrint('background watch: $event');
        if (event is PositionUpdate) _positions++;
        _add(event.toString());
      },
      onError: (Object e) {
        debugPrint('background watch error: $e');
        _add('error: $e');
      },
      onDone: () {
        debugPrint('background watch done');
        _add('done');
        if (mounted) setState(() => _watch = null);
      },
    );
  }

  /// The notification of a watch. The two packages run apart, so their
  /// watches use different notification ids: ending one removes only its
  /// own notification.
  ForegroundNotification _notification([String? text]) =>
      ForegroundNotification(
        channelName: 'Background location',
        title: 'Recording your route',
        text: text,
        id: _always ? 2 : 1,
      );

  Future<void> _stop() async {
    await _subscription?.cancel();
    _subscription = null;
    if (mounted) setState(() => _watch = null);
  }

  void _add(String text) {
    if (!mounted) return;
    final time = TimeOfDay.now().format(context);
    setState(() {
      _events.insert(0, '$time  $text');
      if (_events.length > 20) _events.removeLast();
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Background watch',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        SwitchListTile(
          title: const Text('Go on after the app ends'),
          subtitle: const Text('Needs location at all times'),
          value: _always,
          onChanged: _watch == null ? (v) => setState(() => _always = v) : null,
        ),
        if (_runningElsewhere)
          OutlinedButton(
            onPressed: () async {
              await TrackingAlways.stop();
              if (mounted) setState(() => _runningElsewhere = false);
            },
            child: const Text('Stop the tracking that went on'),
          ),
        _watch == null
            ? FilledButton(
                onPressed: _start,
                child: const Text('Start watching in the background'),
              )
            : FilledButton.tonal(
                onPressed: _stop,
                child: const Text('Stop watching in the background'),
              ),
        if (_watch != null)
          OutlinedButton(
            onPressed: () => _watch?.updateNotification(
              _notification('$_positions positions so far'),
            ),
            child: const Text('Update the notification'),
          ),
        Text('Positions: $_positions', key: const Key('background-count')),
        for (final (i, e) in _events.indexed)
          Text(e, key: ValueKey('background event $i')),
      ],
    );
  }
}
