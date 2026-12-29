import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/compat.dart';

void main() {
  test('versions compare numerically and junk is never older', () {
    expect(versionOlder('2.9.0', '2.10.0'), isTrue);
    expect(versionOlder('2.3.0', '2.3.0'), isFalse);
    expect(versionOlder('', '9.9.9'), isFalse);
    expect(versionOlder('2.3.0-debug', '9.9.9'), isFalse);
  });

  CompatProblem of(Map<String, dynamic> info, [String app = '2.3.0']) => CompatProblem.of(info, appVersion: app);

  test('old desktops that report nothing are not flagged', () {
    expect(of(const {'ok': true}).exists, isFalse);
    expect(of(const {'desktop_version': kMinDesktopVersion, 'min_app_version': '2.3.0', 'auth_protocol': kAuthProtocol}).exists, isFalse);
  });

  test('a mismatch names the side that has to be updated', () {
    expect(of(const {'auth_protocol': kAuthProtocol + 1}).tooOld, TooOld.app);
    expect(of(const {'auth_protocol': kAuthProtocol - 1}).tooOld, TooOld.pc);
    expect(of(const {'desktop_version': '1.0.0', 'auth_protocol': kAuthProtocol}).tooOld, TooOld.pc);
    expect(of(const {'version': '1.0.0'}).tooOld, TooOld.pc); // the name of the field in /health
    final app = of(const {'desktop_version': '9.0.0', 'min_app_version': '9.0.0', 'auth_protocol': kAuthProtocol + 1});
    expect(app.tooOld, TooOld.app);
    expect(app.text, contains('9.0.0 or newer'));
  });

  test('a code of another protocol is not called an unknown code', () {
    expect(CompatProblem.ofQrCode('hyprlink://pair?v=${kAuthProtocol + 1}&t=x').tooOld, TooOld.app);
    expect(CompatProblem.ofQrCode('hyprlink://pair?v=${kAuthProtocol - 1}&t=x').tooOld, TooOld.pc);
    expect(CompatProblem.ofQrCode('hyprlink://pair?v=$kAuthProtocol&t=broken').exists, isFalse);
    expect(CompatProblem.ofQrCode('https://example.org/?v=9').exists, isFalse);
  });

  test('the app works with every desktop from kMinDesktopVersion on', () {
    // A newer route goes in here once the app does without it on an older desktop.
    const mayBeMissing = <String>{'/api/v1/files/stream', '/api/v1/vault/key'};
    final known = File('test/support/routes-$kMinDesktopVersion.txt').readAsLinesSync().toSet();
    final used = <String>{
      for (final dir in ['lib', 'android/app/src/main'])
        for (final file in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart') || f.path.endsWith('.kt')))
          for (final m in RegExp(r'/api/v1/[a-z_/-]+(\.jpg)?').allMatches(file.readAsStringSync())) m[0]!,
    };
    expect(used.length, greaterThan(40));
    expect(used.difference({...known, ...mayBeMissing}), isEmpty);
  });

  test('constants match the desktop side when both repos are checked out', () {
    final py = File('../hyprlink-desktop/hyprlink_desktop/version.py');
    if (!py.existsSync()) return; // CI checks out only this repo
    final src = py.readAsStringSync();
    expect(RegExp(r'^AUTH_PROTOCOL = (\d+)$', multiLine: true).firstMatch(src)!.group(1), '$kAuthProtocol');
    expect(RegExp(r'^MIN_DESKTOP_FOR_APP = "([^"]+)"$', multiLine: true).firstMatch(src)!.group(1), kMinDesktopVersion);
  });
}
