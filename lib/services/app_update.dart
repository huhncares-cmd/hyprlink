import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';

/// A newer version on GitHub.
class UpdateInfo {
  final String version;
  final String notes;
  final int size;
  const UpdateInfo({required this.version, required this.notes, required this.size});
}

enum UpdateStep { idle, checking, downloading, confirming }

/// Updates from the GitHub releases (AppUpdater on the Android side).
///
/// It lives longer than the sheets that show it, so a download goes on when one is closed.
class AppUpdate extends ChangeNotifier {
  AppUpdate._() {
    _channel.setMethodCallHandler(_onProgress);
  }

  static final AppUpdate instance = AppUpdate._();
  static const MethodChannel _channel = MethodChannel('dev.matjeschk.hyprlink/update');

  /// False until Android has answered, and on platforms without the updater.
  bool known = false;

  /// Built and signed like the releases. Android refuses updates for any other build.
  bool official = false;

  /// The store the app came from, '' if there is none.
  String store = '';
  bool enabled = false;
  bool auto = false;

  UpdateStep step = UpdateStep.idle;
  int percent = 0;
  String error = '';

  /// The newer version, once found.
  UpdateInfo? found;

  /// The last check found nothing newer.
  bool upToDate = false;

  Future<void> load() => _status('status');

  Future<void> setEnabled(bool value) => _status('setEnabled', {'enabled': value});

  Future<void> setAuto(bool value) => _status('setAuto', {'enabled': value});

  Future<void> _status(String method, [Map<String, dynamic>? args]) async {
    final res = await _call<Map<dynamic, dynamic>>(method, args);
    if (res == null) return;
    known = true;
    official = res['official'] == true;
    store = (res['store'] ?? '').toString();
    enabled = res['enabled'] == true;
    auto = res['auto'] == true;
    notifyListeners();
  }

  /// Asks GitHub for the newest release.
  Future<void> check() async {
    if (step != UpdateStep.idle) return;
    _set(UpdateStep.checking);
    try {
      _take(await _channel.invokeMethod<Map<dynamic, dynamic>>('check'));
    } on PlatformException catch (e) {
      error = e.message ?? tr("Couldn't check for updates");
    } on MissingPluginException {
      known = false;
    }
    step = UpdateStep.idle;
    notifyListeners();
  }

  /// The daily check when the app opens. Android decides whether it is wanted and due.
  Future<UpdateInfo?> autoCheck() async {
    if (step != UpdateStep.idle) return null;
    final res = await _call<Map<dynamic, dynamic>>('autoCheck');
    if (res == null || step != UpdateStep.idle) return null;
    _take(res);
    notifyListeners();
    return found;
  }

  Future<void> install() async {
    if (found == null || step == UpdateStep.checking || step == UpdateStep.downloading) return;
    // While Android's question is open, this only shows it again.
    if (step == UpdateStep.idle) {
      percent = 0;
      _set(UpdateStep.downloading);
    }
    await _call<void>('install');
  }

  Future<void> cancel() => _call<void>('cancel');

  void _take(Map<dynamic, dynamic>? res) {
    if (res == null) return;
    upToDate = res['newer'] != true;
    found = upToDate
        ? null
        : UpdateInfo(version: (res['version'] ?? '').toString(), notes: (res['notes'] ?? '').toString(), size: (res['size'] as num?)?.toInt() ?? 0);
  }

  void _set(UpdateStep next) {
    step = next;
    error = '';
    notifyListeners();
  }

  Future<void> _onProgress(MethodCall call) async {
    if (call.method != 'progress' || call.arguments is! Map) return;
    final args = call.arguments as Map;
    switch (args['phase']) {
      case 'download':
        percent = (args['percent'] as num?)?.toInt() ?? 0;
        _set(UpdateStep.downloading);
      case 'confirm':
        _set(UpdateStep.confirming);
      case 'cancelled':
        _set(UpdateStep.idle);
      case 'error':
        _set(UpdateStep.idle);
        error = (args['message'] ?? tr('Update failed')).toString();
        notifyListeners();
    }
  }

  Future<T?> _call<T>(String method, [Map<String, dynamic>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @visibleForTesting
  void reset() {
    known = official = enabled = auto = upToDate = false;
    store = error = '';
    percent = 0;
    found = null;
    step = UpdateStep.idle;
  }
}
