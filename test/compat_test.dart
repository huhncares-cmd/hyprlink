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

  test('old desktops that report nothing are not flagged', () {
    expect(compatWarning(const {'ok': true}, appVersion: '2.3.0'), isEmpty);
  });

  test('protocol mismatch, old desktop and old app are reported', () {
    expect(compatWarning({'auth_protocol': kAuthProtocol + 1}, appVersion: '2.3.0'), contains('protocol'));
    expect(compatWarning({'desktop_version': '1.0.0', 'auth_protocol': kAuthProtocol}, appVersion: '2.3.0'),
        contains('too old'));
    expect(compatWarning({'desktop_version': '9.0.0', 'min_app_version': '9.0.0'}, appVersion: '2.3.0'),
        contains('older than the desktop requires'));
    expect(compatWarning({'desktop_version': kMinDesktopVersion, 'min_app_version': '2.3.0', 'auth_protocol': kAuthProtocol},
        appVersion: '2.3.0'), isEmpty);
  });

  test('constants match the desktop side when both repos are checked out', () {
    final py = File('../hyprlink-desktop/hyprlink_desktop/version.py');
    if (!py.existsSync()) return; // CI checks out only this repo
    final src = py.readAsStringSync();
    expect(RegExp(r'^AUTH_PROTOCOL = (\d+)$', multiLine: true).firstMatch(src)!.group(1), '$kAuthProtocol');
    expect(RegExp(r'^MIN_DESKTOP_FOR_APP = "([^"]+)"$', multiLine: true).firstMatch(src)!.group(1), kMinDesktopVersion);
  });
}
