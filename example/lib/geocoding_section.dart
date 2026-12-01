import 'package:material_ui/material_ui.dart';
import 'package:whereabouts/whereabouts.dart';
import 'package:whereabouts_geocoding/whereabouts_geocoding.dart';

/// Forward and reverse geocoding with whereabouts_geocoding. Needs a network
/// connection; reverse geocoding of the current position also needs the
/// location permission.
class GeocodingSection extends StatefulWidget {
  const GeocodingSection({super.key});

  @override
  State<GeocodingSection> createState() => _GeocodingSectionState();
}

class _GeocodingSectionState extends State<GeocodingSection> {
  final _address = TextEditingController(
    text: '1-9-1 Marunouchi, Chiyoda, Tokyo',
  );
  Locale? _locale;
  String _result = 'Tap a button.';
  bool _busy = false;

  static const _locales = <Locale?>[null, Locale('en'), Locale('ja')];

  @override
  void dispose() {
    _address.dispose();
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
      final shown = value is List<Place> ? _describe(value) : '$value';
      text = '$label (${watch.elapsedMilliseconds} ms):\n$shown';
    } on GeocodingException catch (e) {
      text = '$label (${watch.elapsedMilliseconds} ms):\n$e';
    } on WhereaboutsException catch (e) {
      text = '$label (${watch.elapsedMilliseconds} ms):\n$e';
    } catch (e) {
      // ArgumentError for invalid input, or anything unexpected.
      text = '$label: $e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = text;
    });
  }

  static String _describe(List<Place> places) {
    if (places.isEmpty) return 'No result.';
    return [
      for (final p in places)
        [
          p.formattedAddress ?? '(no formatted address)',
          '${p.latitude}, ${p.longitude}',
          [
            if (p.name != null) 'name: ${p.name}',
            if (p.isoCountryCode != null) 'country code: ${p.isoCountryCode}',
            if (p.country != null) 'country: ${p.country}',
            if (p.administrativeArea != null) 'area: ${p.administrativeArea}',
            if (p.subAdministrativeArea != null)
              'sub-area: ${p.subAdministrativeArea}',
            if (p.locality != null) 'locality: ${p.locality}',
            if (p.subLocality != null) 'sub-locality: ${p.subLocality}',
            if (p.thoroughfare != null) 'thoroughfare: ${p.thoroughfare}',
            if (p.subThoroughfare != null)
              'sub-thoroughfare: ${p.subThoroughfare}',
            if (p.postalCode != null) 'postal code: ${p.postalCode}',
          ].join(' · '),
        ].join('\n'),
    ].join('\n\n');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Geocoding', style: Theme.of(context).textTheme.titleMedium),
        DropdownButton<Locale?>(
          value: _locale,
          items: [
            for (final l in _locales)
              DropdownMenuItem(
                value: l,
                child: Text('Locale: ${l?.toLanguageTag() ?? 'device'}'),
              ),
          ],
          onChanged: _busy ? null : (l) => setState(() => _locale = l),
        ),
        TextField(
          controller: _address,
          decoration: const InputDecoration(labelText: 'Address or place'),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _busy
              ? null
              : () => _run(
                  'forward',
                  () => Geocoding.forward(_address.text, locale: _locale),
                ),
          child: const Text('Find address'),
        ),
        FilledButton.tonal(
          onPressed: _busy
              ? null
              : () => _run(
                  'reverse (Tokyo Station)',
                  () => Geocoding.reverse(35.6812, 139.7671, locale: _locale),
                ),
          child: const Text('Address of Tokyo Station'),
        ),
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _run('reverse (current position)', () async {
                  final p = await Whereabouts.current(
                    accuracy: Accuracy.balanced,
                  );
                  return Geocoding.reverse(
                    p.latitude,
                    p.longitude,
                    locale: _locale,
                  );
                }),
          child: const Text('Address of the current position'),
        ),
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _run('isAvailable', Geocoding.isAvailable),
          child: const Text('Is geocoding available?'),
        ),
        const SizedBox(height: 16),
        SelectableText(_result, key: const Key('geocoding-result')),
      ],
    );
  }
}
