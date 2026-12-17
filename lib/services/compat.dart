/// Desktop <-> app compatibility, mirrored by hyprlink_desktop/version.py on the desktop.
///
/// The desktop's /api/v1/live reports its version, pairing protocol and the oldest app it
/// supports. Desktops before 2.4 report none of it: unknown is never treated as a mismatch.
library;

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

/// A short user-facing warning, or '' when app and desktop fit together.
String compatWarning(Map<String, dynamic> live, {required String appVersion}) {
  final proto = live['auth_protocol'];
  if (proto is int && proto != kAuthProtocol) {
    return 'Desktop uses pairing protocol $proto, this app $kAuthProtocol — update HyprLink on both.';
  }
  final desktop = (live['desktop_version'] ?? '').toString();
  if (versionOlder(desktop, kMinDesktopVersion)) {
    return 'HyprLink Desktop v$desktop is too old for this app — update it to v$kMinDesktopVersion or newer.';
  }
  final minApp = (live['min_app_version'] ?? '').toString();
  if (versionOlder(appVersion, minApp)) {
    return 'This app (v$appVersion) is older than the desktop requires — update it to v$minApp or newer.';
  }
  return '';
}
