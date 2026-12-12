# Development

## Requirements

- Flutter 3.50 or later. The repository pins the version in `.fvmrc`; with
  [FVM](https://fvm.app) run `fvm install` once and prefix commands with
  `fvm` (`fvm flutter ...`, `fvm dart ...`).
- Xcode for iOS builds, Android Studio (or the Android SDK) and Java 17 for
  Android builds.
<!-- repo-specific: requirements -->
<!-- /repo-specific -->

<!-- repo-specific: layout -->
## Layout

| Path | Contents |
| --- | --- |
| `packages/whereabouts` | Core package: the location API shared by the other packages. |
| `packages/whereabouts_geocoding` | Forward and reverse geocoding. Independent of the core package. |
| `packages/whereabouts_geofence` | Geofencing, with events while the app is not running. Independent of the core package. |
| `packages/whereabouts_tracking` | Position updates that go on while the app is in the background, with "while using the app" permission. Builds on the core package's watch. |
| `packages/whereabouts_tracking_always` | Tracking that goes on after the app has ended, with "always" permission. Builds on whereabouts_tracking. |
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
  native code linked (whereabouts_geofence's and
  whereabouts_tracking_always's also start the background engine for their
  handlers).
- Native code: Swift on iOS (Swift Package Manager and CocoaPods), Java on
  Android (JNIgen reads the Java sources). Objective-C only where Swift
  cannot be used: the `+load` of whereabouts_geofence and
  whereabouts_tracking_always (Swift forbids `+load`), which must run before any
  Flutter engine when iOS launches the app in the background.
- Packages declare no runtime permissions and no foreground service in
  their Android manifests: the app declares what it uses. The one
  exceptions are whereabouts_tracking and whereabouts_tracking_always,
  which declare their location foreground service and the two install-time
  permissions it needs (`FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`),
  so that only apps that use them get them. Like whereabouts_geofence,
  whereabouts_tracking_always also declares `RECEIVE_BOOT_COMPLETED` and a
  receiver for it.
- iOS code uses only the "when in use" location APIs; the "always"
  authorization APIs are not referenced, except in whereabouts_tracking_always,
  which reads whether the app has "always" permission and creates a
  `CLServiceSession` for it, but never asks for it.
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
<!-- /repo-specific -->

## Checks

Run these before opening a pull request; CI runs the same ones.

<!-- repo-specific: checks -->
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
<!-- /repo-specific -->

<!-- shared: versions -->
## Versions

### Rules

- **Flutter and Dart.** The lowest supported Flutter and Dart versions are
  raised only when a needed feature or fix requires it. `.fvmrc` pins the
  Flutter version used for development and CI, and may move to the latest
  stable release at any time.
- **Flutter beta.** A weekly workflow, which can also be run by hand,
  runs the analysis, the tests, the check of the README code examples and
  the example builds for Android and iOS (with Swift Package Manager and
  with CocoaPods) on the latest Flutter beta, to find breaking changes
  before they reach a stable release. Pull request CI runs on the pinned
  stable version only.
- **Build values follow Flutter.** The values below are the defaults of the
  lowest supported Flutter and of its plugin template. They are reviewed
  together whenever the lowest supported Flutter is raised. There are two
  exceptions: the podspec's `swift_version`, and the JDK of the CI jobs that
  run Robolectric on new Android versions.
- **Android.**
  - `compileSdk` and `minSdk` are Flutter's defaults. Packages do not set
    `targetSdk`; the app does.
  - The Android Gradle Plugin of the packages, the examples and CI, and the
    Kotlin Gradle plugin of the packages that use Kotlin, are the plugin
    template's values. Dependabot does not update them.
  - The examples use the latest Gradle and the latest versions of their
    other plugins.
  - Every `gradle-wrapper.properties` sets `distributionSha256Sum` to the
    checksum Gradle publishes for the distribution, so the wrapper rejects
    any other download. Update it together with `distributionUrl`.
  - Java code compiles for Java 17, and CI uses JDK 17. Only the CI jobs
    that run Robolectric on new Android versions use JDK 21.
  - Every API above `minSdk` sits behind a `Build.VERSION.SDK_INT` check.
    Each package's Android lint checks `NewApi` with `abortOnError = true`,
    and CI runs it.
- **iOS.**
  - The minimum iOS version and the Swift version are Flutter's defaults.
    The podspec's `swift_version` matches the `swift-tools-version` of
    `Package.swift` (not the plugin template's `5.0`).
  - Each package ships a privacy manifest (`PrivacyInfo.xcprivacy`) in its
    sources, declared as a resource in `Package.swift` and bundled by the
    podspec.
  - Packages support both Swift Package Manager and CocoaPods. CI builds
    both, with the current Xcode (`macos-latest`) and with the next Xcode
    (a runner chosen by name).
- **Dependabot.** Packages and examples have separate Gradle entries. The
  package entry ignores the Android Gradle Plugin and the Kotlin Gradle
  plugin; the example entry ignores the Android Gradle Plugin. Every entry
  waits 7 days after a release (`cooldown`), so that a malicious release is
  likely to be found and removed first; security updates do not wait. The
  GitHub Actions entry also updates the actions in `.github/actions/`.
- **GitHub Actions.** Every action is pinned to a full-length commit SHA,
  which the repository settings require. Flutter is installed by
  `.github/actions/setup-flutter`, the same file in every repository: it
  checks the release archive against the SHA-256 and the SDK against the
  commit in Flutter's release list.
- **pub dependencies.**
  - Dependencies use caret ranges (`^`). The lower bound is the oldest
    version that has the needed features and no known bug or vulnerability
    that affects the package. When a fix for such a problem is released, the
    next release raises the lower bound.
  - Each release reviews the changelogs and security advisories of the
    dependencies ([releasing.md](releasing.md)).
  - CI runs analyze and the tests with the versions in `pubspec.lock`,
    which Dependabot updates every week, and again after
    `flutter pub downgrade`.
  - Pull request CI runs `flutter pub get --enforce-lockfile`, which fails
    when `pubspec.lock` does not match the pubspecs or a downloaded package
    does not match its content hash. Commit `pubspec.lock` with every
    change to a pubspec.
- **Where versions are written.** The policy and the values live in this
  document. The README states only the requirements users need: the lowest
  supported Flutter (for example "Flutter 3.50 or later") and the minimum
  OS versions.

### Current values

| Item | Value |
| --- | --- |
| Flutter (lowest supported) | 3.50.0 |
| Dart (lowest supported) | 3.14.0 |
| Android compileSdk | 36 |
| Android minSdk | 24 |
| Android Gradle Plugin | 9.3.1 |
| Kotlin (packages that use Kotlin) | 2.4.20 |
| Java (compilation and CI) | 17 |
| JDK of CI jobs that run Robolectric on new Android | 21 |
| iOS minimum | 15.0 |
| Swift (Package.swift and podspec) | 5.9 |
<!-- /shared -->

<!-- repo-specific: version-exceptions -->
### Exceptions in this repository

- No package uses Kotlin, so the Kotlin row does not apply.
- The Android unit tests (Robolectric) run on JDK 17; no CI job uses
  JDK 21.
<!-- /repo-specific -->

## Pull requests and CI

- Work on a branch, open a pull request and squash-merge it once every CI
  job passes. The squash commit takes the pull request's title and
  description, so write them as the commit message.
- Workflows run with read-only repository permissions (`contents: read`)
  and use no secrets. Pull requests from forks use the `pull_request`
  event, never `pull_request_target`. Workflows of first-time contributors
  wait for approval.
- Actions are pinned to a full commit SHA, with the version in a comment.
  Dependabot updates them.
- Pull requests that change only Markdown files and `docs/` skip the builds
  and tests that the change cannot affect; required checks still report.

<!-- repo-specific: ci -->
CI (`.github/workflows/ci.yaml`) runs these jobs on the stable Flutter in
`.fvmrc`: `analyze-test`, `analyze-test-lowest`, `build-android` and
`android-unit-test` (each with and without Google Play services),
`android-lint`, `web-test`, `build-ios` (Swift Package Manager),
`build-ios-cocoapods`, and `build-ios-xcode-27` with Swift Package Manager
and CocoaPods. For pull requests that change only `*.md` files and `docs/`,
a `changes` job runs first; only `analyze-test` does real work, and the
required checks still report with their steps skipped. The weekly workflow
(`.github/workflows/weekly.yaml`) runs the analysis, the tests (with the web
tests), and the Android (with and without Google Play services) and iOS
(Swift Package Manager and CocoaPods) example builds on the latest Flutter
beta.
<!-- /repo-specific -->

## History and commits

- Everything pushed is public and stays in the history, even after it is
  removed from a later commit. Check the diff and the commit message before
  every push.
- Never commit secrets (tokens, keys, passwords) or personal details (email
  addresses, local paths, user or machine names), including in scripts,
  sample output and logs.
- Commits use the GitHub `noreply` email address.
- `main` is changed only through pull requests; its history is never
  rewritten.

Releases follow [releasing.md](releasing.md).
