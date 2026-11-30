import 'package:material_ui/material_ui.dart';
import 'package:whereabouts/whereabouts.dart';

// The example does not ask for the location permission itself. Grant it in
// the system settings, or from the command line:
//   iOS simulator:    xcrun simctl privacy booted grant location com.ttechapp.whereaboutsExample
//   Android emulator: adb shell pm grant com.ttechapp.whereabouts_example android.permission.ACCESS_FINE_LOCATION

void main() {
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
            onChanged: _busy ? null : (a) => setState(() => _accuracy = a!),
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
        ],
      ),
    );
  }
}
