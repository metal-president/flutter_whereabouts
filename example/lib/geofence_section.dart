import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_geofence/whereabouts_geofence.dart';

/// Runs for every geofence event, also when iOS or Android starts the app in
/// the background for it. Set in `main`.
@pragma('vm:entry-point')
void onGeofence(GeofenceEvent event) {
  debugPrint('geofence handler: $event');
}

/// Geofencing with whereabouts_geofence. Needs location at all times and
/// precise location; geofences trigger reliably only on a real device.
class GeofenceSection extends StatefulWidget {
  const GeofenceSection({super.key});

  @override
  State<GeofenceSection> createState() => _GeofenceSectionState();
}

class _GeofenceSectionState extends State<GeofenceSection> {
  String _result = 'Tap a button.';
  bool _busy = false;
  final List<String> _events = [];
  StreamSubscription<GeofenceEvent>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = Geofencing.events.listen((event) {
      if (!mounted) return;
      final time = TimeOfDay.now().format(context);
      setState(() {
        _events.insert(0, '$time  ${event.id}: ${event.transition.name}');
        if (_events.length > 20) _events.removeLast();
      });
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
    String text;
    try {
      final value = await call();
      text = '$label:\n${value ?? 'done'}';
    } on GeofenceException catch (e) {
      text = '$label:\n$e';
    } on WhereaboutsException catch (e) {
      text = '$label:\n$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = text;
    });
  }

  Future<Object?> _addHere() async {
    final p = await Whereabouts.current(accuracy: Accuracy.high);
    await Geofencing.add(
      Geofence.circle(
        id: 'here',
        latitude: p.latitude,
        longitude: p.longitude,
        radius: 150,
        initialTrigger: true,
      ),
    );
    return 'Added "here" around ${p.latitude}, ${p.longitude}.';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Geofencing', style: Theme.of(context).textTheme.titleMedium),
        FilledButton(
          onPressed: _busy ? null : () => _run('add', _addHere),
          child: const Text('Add a 150 m geofence here'),
        ),
        FilledButton.tonal(
          onPressed: _busy
              ? null
              : () => _run('registered', () async {
                  final list = await Geofencing.registered();
                  return list.isEmpty ? 'None.' : list.join('\n');
                }),
          child: const Text('Registered geofences'),
        ),
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _run('removeAll', Geofencing.removeAll),
          child: const Text('Remove all geofences'),
        ),
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _run('capabilities', Geofencing.capabilities),
          child: const Text('Capabilities'),
        ),
        const SizedBox(height: 16),
        SelectableText(_result, key: const Key('geofence-result')),
        for (final e in _events) Text(e, key: ValueKey('geofence $e')),
      ],
    );
  }
}
