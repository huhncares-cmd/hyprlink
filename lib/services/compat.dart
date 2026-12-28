/// Desktop <-> app compatibility, mirrored by hyprlink_desktop/version.py on the desktop.
///
/// The desktop's /api/v1/live reports its version, pairing protocol and the oldest app it
/// supports. Desktops before 2.4 report none of it: unknown is never treated as a mismatch.
///
/// Released versions stay in use for a long time, so changes have to work with older desktops:
/// ignore unknown fields, have a default for missing ones, and treat a new route as something that
/// may not be there (test/compat_test.dart knows the old ones). If a break cannot be avoided, raise
/// the numbers here and on the desktop: then the app says so at every start (CompatSheet).
library;

import '../l10n/l10n.dart';

/// Pairing/auth protocol this app speaks (desktop: AUTH_PROTOCOL).
const int kAuthProtocol = 2;

/// Oldest HyprLink Desktop this app works with (desktop: MIN_DESKTOP_FOR_APP).
const String kMinDesktopVersion = '2.3.0';

final RegExp _strict = RegExp(r'^(\d{1,4})\.(\d{1,4})\.(\d{1,4})$');

List<int>? parseVersion(String raw) {
  final m = _strict.firstMatch(raw.trim());
  if (m == null) return null;
  return [int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!)];
}

/// True if [a] is strictly older than [b]; unparsable versions compare as "not older".
bool versionOlder(String a, String b) {
  final va = parseVersion(a), vb = parseVersion(b);
  if (va == null || vb == null) return false;
  for (var i = 0; i < 3; i++) {
    if (va[i] != vb[i]) return va[i] < vb[i];
  }
  return false;
}

/// Which side has to be updated.
enum TooOld { nothing, app, pc }

/// Why app and desktop do not fit together, or [CompatProblem.none].
class CompatProblem {
  static const none = CompatProblem._(TooOld.nothing, '');

  final TooOld tooOld;
  final String text;
  const CompatProblem._(this.tooOld, this.text);

  bool get exists => tooOld != TooOld.nothing;

  /// From /api/v1/live, or /api/v1/health, which also answers without a login.
  factory CompatProblem.of(Map<String, dynamic> info, {required String appVersion}) {
    final proto = info['auth_protocol'];
    final desktop = (info['desktop_version'] ?? info['version'] ?? '').toString();
    final minApp = (info['min_app_version'] ?? '').toString();
    if (versionOlder(appVersion, minApp)) {
      return CompatProblem._(TooOld.app, tr('This app ({version}) is too old for your PC. Update it to {min} or newer.', {'version': appVersion, 'min': minApp}));
    }
    if (versionOlder(desktop, kMinDesktopVersion)) {
      return CompatProblem._(TooOld.pc, tr('HyprLink on your PC ({version}) is too old for this app. Update it to {min} or newer.', {'version': desktop, 'min': kMinDesktopVersion}));
    }
    return CompatProblem._ofProtocol(proto);
  }

  /// From the QR code of a PC, which carries the protocol too.
  factory CompatProblem.ofQrCode(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'hyprlink' || uri.host != 'pair') return none;
    return CompatProblem._ofProtocol(int.tryParse(uri.queryParameters['v'] ?? ''));
  }

  factory CompatProblem._ofProtocol(Object? proto) {
    if (proto is int && proto > kAuthProtocol) return CompatProblem._(TooOld.app, tr('This app is too old for HyprLink on your PC. Update the app.'));
    if (proto is int && proto < kAuthProtocol) return CompatProblem._(TooOld.pc, tr('HyprLink on your PC is too old for this app. Update it.'));
    return none;
  }
}
