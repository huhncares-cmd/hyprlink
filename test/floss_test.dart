// HyprLink is free software and lives on F-Droid: no proprietary parts, no trackers, and every
// bundled font comes with its licence. Nothing is fetched at runtime, with one exception F-Droid
// allows: an update of the app itself that the user asks for. This fails before F-Droid does.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Iterable<File> _files(String dir, List<String> endings) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => endings.any(f.path.endsWith) && !f.path.contains('/build/') && !f.path.contains('/.gradle/'));

void main() {
  final unfree = RegExp(
    r'com\.google\.(android\.gms|firebase|mlkit|android\.play|ads)|play-services|firebase|crashlytics|'
    r'com\.facebook\.|io\.sentry|sentry_flutter|com\.bugsnag|google_fonts|google_mobile_ads|onesignal|appcenter|amplitude|mixpanel',
    caseSensitive: false,
  );

  test('no proprietary library or tracker in the build', () {
    final sources = [
      File('pubspec.yaml'),
      File('pubspec.lock'),
      ..._files('android', ['.kts', '.gradle', '.kt', '.java', '.xml', '.toml', '.properties']),
      ..._files('lib', ['.dart']),
    ];
    expect(sources.length, greaterThan(20));
    for (final f in sources) {
      expect(unfree.firstMatch(f.readAsStringSync())?.group(0), isNull, reason: f.path);
    }
  });

  test('the build only uses repositories F-Droid accepts', () {
    for (final f in _files('android', ['.kts', '.gradle'])) {
      final repos = RegExp(r'maven\s*[({][^)}]*').allMatches(f.readAsStringSync()).map((m) => m.group(0)!);
      expect(repos.where((r) => !r.contains('repo.maven.apache.org')), isEmpty, reason: f.path);
    }
  });

  test('no ready-made binaries in the repository', () {
    final tracked = Process.runSync('git', ['ls-files']).stdout.toString().split('\n');
    expect(tracked.where((f) => RegExp(r'\.(jar|aar|so|apk|aab|dex|exe)\$').hasMatch(f) && !f.endsWith('gradle-wrapper.jar')), isEmpty);
  });

  test('no code loads fonts or programs from the network', () {
    for (final f in _files('lib', ['.dart'])) {
      final code = f.readAsStringSync();
      expect(code, isNot(contains('FontLoader(')), reason: f.path);
      // Links to the source code or the licence are fine, fetching from them is not.
      expect(RegExp(r'https?://\S*\.(ttf|otf|woff2?|js|wasm|apk)\b').hasMatch(code), isFalse, reason: f.path);
    }
  });

  test('only the updater downloads an app, and it is opt-in as F-Droid demands', () {
    final kotlin = _files('android/app/src/main', ['.kt']).toList();
    final loading = kotlin.where((f) => RegExp(r'github\.com|\.apk"|createSession').hasMatch(f.readAsStringSync()));
    expect(loading.map((f) => f.uri.pathSegments.last), ['AppUpdater.kt']);
    final updater = loading.single.readAsStringSync();
    // Off for an app from a store, and no check by itself anywhere, until the user switches it on.
    expect(updater, contains('prefs.getBoolean(KEY_ENABLED, !store)'));
    expect(updater, contains('prefs.getBoolean(KEY_AUTO, false)'));
    // Switching it on says what it means, and declining is as easy as accepting.
    expect(File('lib/widgets/settings_sheet.dart').readAsStringSync(), contains('skip the checks'));
  });

  test('every bundled font has its licence next to it, in the app and in the README', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final main = File('lib/main.dart').readAsStringSync();
    final readme = File('README.md').readAsStringSync();
    final fonts = RegExp(r'asset: (assets/fonts/\S+\.[to]tf)').allMatches(pubspec).map((m) => m.group(1)!).toList();
    expect(fonts, isNotEmpty);
    for (final font in fonts) {
      final licence = font.contains('GoogleSansFlex') ? 'GoogleSansFlex-OFL' : font.contains('JetBrainsMono') ? 'JetBrainsMono-OFL' : null;
      expect(licence, isNotNull, reason: '$font: add its licence text');
      expect(File('assets/fonts/$licence.txt').readAsStringSync(), contains('SIL OPEN FONT LICENSE'));
      expect(pubspec, contains('assets/fonts/$licence.txt'));
      expect(main, contains(licence!));
      expect(readme, contains('assets/fonts/$licence.txt'));
    }
  });
}
