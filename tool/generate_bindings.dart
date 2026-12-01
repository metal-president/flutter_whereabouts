// Regenerates the FFI (iOS) and JNI (Android) bindings of every package.
//
//   dart run tool/generate_bindings.dart [package ...]
//
// iOS: for a package with `ios/<package>/Sources/<package>/*Bridge.swift`,
// emits the Objective-C header of the Swift bridge with `swiftc` and runs
// FFIgen on it. Output: lib/src/native/ios_bindings.g.dart.
//
// Android: for a package with `*Bridge.java` in its Java sources, runs
// JNIgen. Output: lib/src/native/android_bindings.g.dart. Needs a previous
// `flutter build apk --config-only` of the example so Gradle can resolve the
// compile classpath.
import 'dart:io';

import 'package:ffigen/ffigen.dart' as ffi;
import 'package:jnigen/jnigen.dart' as jni;

Future<void> main(List<String> args) async {
  final root = Directory.fromUri(Platform.script.resolve('..'));
  final packages =
      Directory.fromUri(root.uri.resolve('packages/'))
          .listSync()
          .whereType<Directory>()
          .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
          .where((name) => args.isEmpty || args.contains(name))
          .toList()
        ..sort();
  for (final name in packages) {
    final dir = root.uri.resolve('packages/$name/');
    await _ios(root.uri, dir, name);
    await _android(root.uri, dir, name);
  }
}

Future<void> _ios(Uri root, Uri dir, String name) async {
  final sources = Directory.fromUri(dir.resolve('ios/$name/Sources/$name/'));
  if (!sources.existsSync()) return;
  final swift = sources
      .listSync()
      .whereType<File>()
      .where(
        (f) => f.path.endsWith('.swift') && !f.path.endsWith('Plugin.swift'),
      )
      .toList();
  final bridges = swift.where((f) => f.path.endsWith('Bridge.swift')).toList();
  if (bridges.isEmpty) return;
  stdout.writeln('ffigen: $name');
  final header = root.resolve('.dart_tool/whereabouts_bindings/$name-Swift.h');
  Directory.fromUri(header.resolve('.')).createSync(recursive: true);
  final sdk =
      (Process.runSync('xcrun', ['--sdk', 'iphoneos', '--show-sdk-path']).stdout
              as String)
          .trim();
  final swiftc = Process.runSync('xcrun', [
    'swiftc',
    '-sdk',
    sdk,
    '-target',
    'arm64-apple-ios15.0',
    '-module-name',
    name,
    '-parse-as-library',
    '-typecheck',
    '-emit-objc-header',
    '-emit-objc-header-path',
    header.toFilePath(),
    // Objective-C helper targets (with a module map in include/).
    for (final include
        in Directory.fromUri(dir.resolve('ios/$name/Sources/'))
            .listSync()
            .whereType<Directory>()
            .map((d) => Directory('${d.path}/include'))
            .where((d) => d.existsSync())) ...['-I', include.path],
    for (final f in swift) f.path,
  ]);
  if (swiftc.exitCode != 0) {
    stderr.write(swiftc.stderr);
    exit(swiftc.exitCode);
  }
  final classes = {
    for (final f in bridges) f.uri.pathSegments.last.replaceAll('.swift', ''),
  };
  await ffi.FfiGenerator(
    input: ffi.Input(entryPoints: [header]),
    output: ffi.Output(
      dart: ffi.DartOutput(
        path: dir.resolve('lib/src/native/ios_bindings.g.dart'),
      ),
      objectiveCFile: root.resolve('.dart_tool/whereabouts_bindings/$name.g.m'),
      preamble: '// ignore_for_file: type=lint',
    ),
    objectiveC: const ffi.ObjectiveC(),
    visitors: [
      ffi.Visitor(
        objCInterface: (node) =>
            node.isIncluded = classes.contains(node.originalName),
        enumClass: (node) => node.silenceWarning = true,
      ),
    ],
  ).generate();
}

Future<void> _android(Uri root, Uri dir, String name) async {
  final javaDir = Directory.fromUri(
    dir.resolve('android/src/main/java/com/t_tech_app/$name/'),
  );
  if (!javaDir.existsSync()) return;
  final classes = javaDir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('Bridge.java'))
      .map(
        (f) =>
            'com.t_tech_app.$name.${f.uri.pathSegments.last.replaceAll('.java', '')}',
      )
      .toList();
  if (classes.isEmpty) return;
  stdout.writeln('jnigen: $name');
  await jni.JniGenerator(
    input: jni.Input(
      classes: classes,
      sourcePath: [dir.resolve('android/src/main/java/')],
      androidSdk: jni.AndroidSdk(
        addGradleDeps: true,
        androidExample: root.resolve('example/'),
      ),
    ),
    output: jni.Output(
      dart: jni.DartOutput(
        path: dir.resolve('lib/src/native/android_bindings.g.dart'),
        structure: jni.OutputStructure.singleFile,
      ),
    ),
  ).generate();
}
