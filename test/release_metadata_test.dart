// Release metadata must stay consistent, or F-Droid's reproducible-build check fails silently:
// F-Droid rebuilds every tag and only ships it if its APK is byte-identical to the GitHub one,
// which needs the same Flutter SDK and the same NDK (AGP strips the native libs with it).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

String? _match(String text, String pattern) => RegExp(pattern, multiLine: true).firstMatch(text)?.group(1);

void main() {
  final pubspec = _read('pubspec.yaml');
  final gradle = _read('android/app/build.gradle.kts');
  final recipe = _read('packaging/fdroid/dev.matjeschk.hyprlink.yml');
  final release = _read('.github/workflows/release.yml');
  final ci = _read('.github/workflows/ci.yml');

  final flutterVersion = _match(pubspec, r'^  flutter:\s*"?(\d+\.\d+\.\d+)"?\s*$');
  final ndkVersion = _match(gradle, r'^\s*ndkVersion = "([0-9.]+)"');

  test('pubspec pins an exact Flutter release', () {
    expect(flutterVersion, isNotNull, reason: 'environment.flutter must be an exact x.y.z version');
  });

  test('both workflows take Flutter from pubspec.yaml', () {
    for (final wf in [release, ci]) {
      expect(wf, contains('flutter-version-file: pubspec.yaml'));
      expect(wf, isNot(contains("flutter-version: '")));
    }
  });

  test('the F-Droid recipe builds with the same Flutter and NDK', () {
    expect(_match(recipe, r'^\s*- flutter@(\S+)$'), flutterVersion,
        reason: 'update the srclib pin in the recipe (and the fdroiddata MR) with the Flutter bump');
    expect(recipe, contains(r"git -C $$flutter$$ checkout"),
        reason: 'new F-Droid build entries must follow pubspec.yaml, not the copied srclib pin');
    expect(ndkVersion, isNotNull, reason: 'ndkVersion must be pinned in build.gradle.kts');
    expect(_match(recipe, r'^\s*ndk:\s*(\S+)$'), ndkVersion);
  });

  test('the pinned NDK is the one this Flutter release expects', () {
    final root = Platform.environment['FLUTTER_ROOT'];
    final ext = File('$root/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt');
    if (root == null || !ext.existsSync()) {
      markTestSkipped('FLUTTER_ROOT not available');
      return;
    }
    final expected = _match(ext.readAsStringSync(), r'val ndkVersion: String = "([0-9.]+)"');
    expect(ndkVersion, expected,
        reason: 'Flutter changed its NDK: update ndkVersion in build.gradle.kts and `ndk:` in the recipe');
  });

  test('F-Droid only follows stable release tags that have a signed APK', () {
    final pattern = _match(recipe, r'^UpdateCheckMode: Tags (.+)$');
    expect(pattern, isNotNull, reason: 'without a pattern the bot also builds -rc tags');
    final re = RegExp(pattern!);
    expect(re.hasMatch('v2.4.0'), isTrue);
    expect(re.hasMatch('v2.4.0-rc.1'), isFalse);
    // release.yml publishes exactly these tags, under exactly this name.
    expect(release, contains(r"'v[0-9]+.[0-9]+.[0-9]+'"));
    expect(release, contains(r'APK_NAME="hyprlink-${TAG}.apk"'));
    expect(recipe, contains('/releases/download/v%v/hyprlink-v%v.apk'));
  });

  test('the store texts exist in both languages and fit', () {
    final code = _match(pubspec, r'^version: .+\+(\d+)');
    for (final lang in const ['en-US', 'de-DE']) {
      final folder = 'fastlane/metadata/android/$lang';
      expect(_read('$folder/short_description.txt').trim().length, inInclusiveRange(20, 80), reason: lang);
      expect(_read('$folder/full_description.txt').trim().length, inInclusiveRange(500, 4000), reason: lang);
      expect(_read('$folder/title.txt').trim(), 'HyprLink');
      // F-Droid cuts off longer ones. German exists since version code 17.
      final notes = File('$folder/changelogs/$code.txt');
      if (lang == 'en-US' || int.parse(code!) >= 17) expect(notes.readAsStringSync().trim().length, inInclusiveRange(1, 500), reason: lang);
    }
  });

  test('the German notes stand where the updater looks for them', () {
    expect(release.indexOf('### Deutsch'), greaterThan(release.indexOf('### Verification')));
    expect(_read('android/app/src/main/kotlin/dev/matjeschk/hyprlink/AppUpdater.kt'), contains('GERMAN = "### Deutsch'));
  });

  test('release signing keeps the APK bytes F-Droid compares', () {
    expect(release, contains('--alignment-preserved'));
    expect(release, contains('--v1-signing-enabled false'));
    final signer = _match(recipe, r'^AllowedAPKSigningKeys: ([0-9a-f]{64})$');
    expect(signer, isNotNull);
    // The updater only offers itself to builds with this signature.
    expect(_read('android/app/src/main/kotlin/dev/matjeschk/hyprlink/AppUpdater.kt'), contains('SIGNER = "$signer"'));
  });
}
