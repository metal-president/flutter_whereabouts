import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_tracking_always/whereabouts_tracking_always.dart';
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

import 'background_section.dart';
import 'geocoding_section.dart';
import 'geofence_section.dart';

// The example does not ask for the location permission itself. Grant it in
// the system settings, or from the command line:
//   iOS simulator:    xcrun simctl privacy booted grant location com.t-tech-app.whereaboutsExample
//   Android emulator: adb shell pm grant com.t_tech_app.whereabouts_example android.permission.ACCESS_FINE_LOCATION
// Geofencing, and tracking that goes on after the app has ended, also need
// location at all times:
//   iOS simulator:    xcrun simctl privacy booted grant location-always com.t-tech-app.whereaboutsExample
//   Android emulator: adb shell pm grant com.t_tech_app.whereabouts_example android.permission.ACCESS_BACKGROUND_LOCATION
// The notification of the tracking watch needs, on Android 13 and later:
//   Android emulator: adb shell pm grant com.t_tech_app.whereabouts_example android.permission.POST_NOTIFICATIONS

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Geofencing.setBackgroundHandler(onGeofence);
  await TrackingAlways.setBackgroundHandler(onBackgroundLocation);
  runApp(const ExampleApp());
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'whereabouts example',
      home: LocationPage(),
    );
  }
}

class LocationPage extends StatefulWidget {
  const LocationPage({super.key});

  @override
  State<LocationPage> createState() => _LocationPageState();
}

class _LocationPageState extends State<LocationPage> {
  Accuracy _accuracy = Accuracy.high;
  String _result = 'Tap a button.';
  bool _busy = false;

  double _distanceFilter = 0;
  bool _filter = false;
  LocationWatch? _watch;
  StreamSubscription<LocationEvent>? _subscription;
  final List<String> _events = [];

  WatchSettings get _watchSettings => WatchSettings(
    accuracy: _accuracy,
    distanceFilter: _distanceFilter,
    filter: _filter
        ? const PositionFilter(
            maxAccuracy: 50,
            maxAge: Duration(seconds: 30),
            maxSpeed: 70,
          )
        : const PositionFilter(),
  );

  void _startWatch() {
    final watch = Whereabouts.watch(_watchSettings);
    setState(() {
      _watch = watch;
      _events.clear();
    });
    _subscription = watch.events.listen(
      (event) => _addEvent(event.toString()),
      onError: (Object e) => _addEvent('error: $e'),
      onDone: () {
        _addEvent('done');
        if (mounted) setState(() => _watch = null);
      },
    );
  }

  Future<void> _stopWatch() async {
    await _subscription?.cancel();
    _subscription = null;
    if (mounted) setState(() => _watch = null);
  }

  void _addEvent(String text) {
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

  Future<void> _run(String label, Future<Object?> Function() call) async {
    setState(() {
      _busy = true;
      _result = '$label…';
    });
    final watch = Stopwatch()..start();
    String text;
    try {
      final value = await call();
      text = '$label (${watch.elapsedMilliseconds} ms):\n${value ?? 'null'}';
    } on WhereaboutsException catch (e) {
      text = '$label (${watch.elapsedMilliseconds} ms):\n$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = text;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('whereabouts example')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButton<Accuracy>(
            value: _accuracy,
            items: [
              for (final a in Accuracy.values)
                DropdownMenuItem(value: a, child: Text('Accuracy: ${a.name}')),
            ],
            onChanged: _busy
                ? null
                : (a) {
                    setState(() => _accuracy = a!);
                    _watch?.update(_watchSettings);
                  },
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy
                ? null
                : () => _run(
                    'current',
                    () => Whereabouts.current(accuracy: _accuracy),
                  ),
            child: const Text('Current position'),
          ),
          FilledButton.tonal(
            onPressed: _busy
                ? null
                : () => _run(
                    'current (maxAge 1 min)',
                    () => Whereabouts.current(
                      accuracy: _accuracy,
                      maxAge: const Duration(minutes: 1),
                    ),
                  ),
            child: const Text('Current position, cached up to 1 minute'),
          ),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _run('lastKnown', Whereabouts.lastKnown),
            child: const Text('Last known position'),
          ),
          const SizedBox(height: 16),
          SelectableText(_result, key: const Key('result')),
          const Divider(height: 32),
          Text('Watch', style: Theme.of(context).textTheme.titleMedium),
          DropdownButton<double>(
            value: _distanceFilter,
            items: [
              for (final d in const [0.0, 10.0, 100.0])
                DropdownMenuItem(
                  value: d,
                  child: Text('Distance filter: ${d.toInt()} m'),
                ),
            ],
            onChanged: (d) {
              setState(() => _distanceFilter = d!);
              // Applied while the watch runs, without subscribing again.
              _watch?.update(_watchSettings);
            },
          ),
          SwitchListTile(
            title: const Text('Filter positions'),
            subtitle: const Text('Accuracy 50 m, age 30 s, speed 70 m/s'),
            value: _filter,
            onChanged: (v) {
              setState(() => _filter = v);
              _watch?.update(_watchSettings);
            },
          ),
          _watch == null
              ? FilledButton(
                  onPressed: _startWatch,
                  child: const Text('Start watching'),
                )
              : FilledButton.tonal(
                  onPressed: _stopWatch,
                  child: const Text('Stop watching'),
                ),
          for (final e in _events) Text(e, key: ValueKey(e)),
          const Divider(height: 32),
          const BackgroundSection(),
          const Divider(height: 32),
          const GeocodingSection(),
          const Divider(height: 32),
          const GeofenceSection(),
        ],
      ),
    );
  }
}
