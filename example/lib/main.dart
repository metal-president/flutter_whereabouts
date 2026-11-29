import 'package:material_ui/material_ui.dart';

// The whereabouts package has no iOS or Android implementation yet; the
// example depends on it so that CI builds and links its native code.

void main() {
  runApp(const ExampleApp());
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'whereabouts example',
      home: Scaffold(body: Center(child: Text('whereabouts example'))),
    );
  }
}
