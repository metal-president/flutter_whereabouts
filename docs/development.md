# Development

## Requirements

- Flutter 3.50 or later. The repository pins the version in `.fvmrc`; with
  [FVM](https://fvm.app) run `fvm install` once and prefix commands with
  `fvm` (`fvm flutter ...`, `fvm dart ...`).
- Xcode for iOS builds, Android Studio (or the Android SDK) and Java 17 for
  Android builds.

## Layout

| Path | Contents |
| --- | --- |
| `packages/whereabouts` | Core package: the location API shared by the other packages. |
| `packages/whereabouts_geocoding` | Forward and reverse geocoding. Independent of the core package. |
| `packages/whereabouts_geofence` | Geofencing, with events while the app is not running. Independent of the core package. |
| `example` | Example app; CI builds it for Android and iOS. |
| `tool` | Repository scripts. |
| `docs` | Development and release notes. |

More packages are added to `packages/` (and to the `workspace` list of the
root `pubspec.yaml`) when work on them starts.

The repository is a [Dart pub workspace](https://dart.dev/tools/pub/workspaces):
one `flutter pub get` at the root resolves every package.

```bash
fvm flutter pub get
```

## Package rules

- No platform channels: iOS code is called through the Objective-C runtime
  with FFI (`package:objective_c`, FFIgen), Android code through JNI
  (`package:jni`, JNIgen). Each plugin's registration class only keeps the
  native code linked (whereabouts_geofence's also starts the background
  engine for its handler).
- Native code: Swift on iOS (Swift Package Manager), Java on Android
  (JNIgen reads the Java sources). Objective-C only where Swift cannot be
  used: whereabouts_geofence's `+load` (Swift forbids `+load`), which must
  run before any Flutter engine when iOS launches the app in the
  background.
- Minimums: Flutter 3.50, Dart 3.14, iOS 15.0, Android minSdk 24
  (compileSdk 36).
- Packages declare no runtime permissions and no foreground service in
  their Android manifests: the app declares what it uses.
- iOS code uses only the "when in use" location APIs; the "always"
  authorization APIs are not referenced.
- Each iOS package ships a privacy manifest (`PrivacyInfo.xcprivacy`). The
  packages send no data off the device, so they declare no collected data
  types. A package that uses a required-reason API (such as `UserDefaults`)
  declares it under `NSPrivacyAccessedAPITypes` in its own manifest.
- Android: Google Play services location is optional. The Gradle property
  `whereabouts.useGms` (default `true`) picks the source set:
  `android/src/gms/java` (Play services) or `android/src/platform/java`
  (the platform `LocationManager`). An app turns Play services off in its
  `android/gradle.properties`:

  ```properties
  whereabouts.useGms=false
  ```

## Inside a package

| Path | Contents |
| --- | --- |
| `lib/<package>.dart` | The public library. |
| `lib/testing.dart` | Fakes for app tests (`lib/src/testing/`). |
| `lib/src/platform.dart` | The internal interface each platform implements, and the registry that picks one (or the fake installed by a test). |
| `lib/src/native/*.g.dart` | Generated bindings; do not edit. |
| `ios/<package>/Sources/<package>/*Bridge.swift` | The Swift bridge. |
| `android/src/main/java/.../*Bridge.java` | The Java bridge. |

## Bindings

After changing a Swift or Java bridge, regenerate the bindings (needs Xcode
and the Android SDK):

```bash
cd example && fvm flutter build apk --config-only && cd ..
fvm dart run tool/generate_bindings.dart [package ...]
```

## Checks

Run these before opening a pull request; CI runs the same ones.

```bash
fvm dart format packages example tool
fvm flutter analyze packages example tool
fvm dart run tool/check_readme_snippets.dart && fvm flutter analyze build/readme_snippets
```

Tests:

```bash
cd packages/<package> && fvm flutter test
```

Example builds:

```bash
cd example
fvm flutter build apk --debug
fvm flutter build apk --debug -Pwhereabouts.useGms=false
fvm flutter build ios --simulator --debug
```

## Workflow

Work on a branch, open a pull request and squash-merge it once CI passes.
Releases follow [releasing.md](releasing.md).
