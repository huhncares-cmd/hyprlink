
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../models/hypr_models.dart';

/// A file of another app. It is read while it is sent, so only its address is known here.
class PhoneFile {
  final String uri;
  final String name;

  /// -1 while the other app does not say.
  final int size;
  const PhoneFile({required this.uri, required this.name, this.size = -1});

  static List<PhoneFile> listFrom(Object? raw) => [
        for (final f in jsonMaps(raw))
          if ((f['uri'] ?? '').toString().isNotEmpty) PhoneFile(uri: f['uri'].toString(), name: (f['name'] ?? 'file').toString(), size: (f['size'] as num?)?.toInt() ?? -1),
      ];
}

/// Thin wrappers around the Android side (MainActivity).
class Native {
  Native._();

  static const MethodChannel files = MethodChannel('dev.matjeschk.hyprlink/files');
  static const MethodChannel _store = MethodChannel('dev.matjeschk.hyprlink/store');

  static Future<List<PhoneFile>> pickFiles() async => PhoneFile.listFrom(await files.invokeMethod<dynamic>('pickFiles'));

  /// What another app shared since the last call. It waits on the Android side, also until the phone is paired.
  static Future<Map<dynamic, dynamic>?> takeShared() async {
    final shared = await files.invokeMethod<dynamic>('consumeSharedIntent');
    return shared is Map ? shared : null;
  }

  /// Writes [bytes] to a private FileProvider cache file and opens it with the appropriate Android app.
  static Future<bool> openFileOnPhone(String name, Uint8List bytes) async {
    try {
      return await files.invokeMethod<bool>('openFileBytes', {'filename': name, 'bytes': bytes}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Native Android ClipboardManager read (handles plain text, HTML, URIs, and styled text reliably).
  static Future<String> getClipboard() async {
    try {
      return await files.invokeMethod<String>('getClipboardText') ?? '';
    } catch (_) {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    }
  }

  /// Reads text, image, or file URI from Android's ClipboardManager.
  static Future<Map<String, dynamic>> getClipboardItem() async {
    try {
      final res = await files.invokeMapMethod<String, dynamic>('getClipboardItem');
      if (res != null) return res;
    } catch (_) {}
    final text = await getClipboard();
    return text.isNotEmpty ? {'kind': 'text', 'text': text} : {'kind': 'empty'};
  }

  /// Native Android ClipboardManager write (also updates loop-guard in MainActivity for live sync).
  static Future<bool> setClipboard(String text) async {
    if (text.isEmpty) return false;
    try {
      final ok = await files.invokeMethod<bool>('setClipboardText', {'text': text}) ?? false;
      if (ok) return true;
    } catch (_) {}
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  }

  /// Puts an image or file into Android's ClipboardManager via FileProvider so it can be pasted directly.
  static Future<bool> setClipboardMedia(String filename, Uint8List bytes, {String mediaId = ''}) async {
    if (bytes.isEmpty) return false;
    try {
      return await files.invokeMethod<bool>('setClipboardMedia', {
            'filename': filename,
            'media_id': mediaId,
            'bytes': bytes,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setAutoClipboardSync(bool enabled) async {
    try {
      await files.invokeMethod<void>('setAutoClipboardSync', {'enabled': enabled});
    } catch (_) {}
  }

  static Future<void> setAutoClipboardMediaSync(bool enabled) async {
    try {
      await files.invokeMethod<void>('setAutoClipboardMediaSync', {'enabled': enabled});
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> phoneStatus() async {
    try {
      final res = await files.invokeMapMethod<String, dynamic>('getPhoneStatus');
      return res ?? const {};
    } on PlatformException {
      return const {};
    }
  }

  static Future<Map<String, dynamic>> appInfo() async {
    try {
      final res = await files.invokeMapMethod<String, dynamic>('getAppInfo');
      return res ?? const {};
    } on PlatformException {
      return const {};
    } on MissingPluginException {
      return const {};
    }
  }

  static Future<void> ring() async {
    try {
      await files.invokeMethod<void>('ringFindMyPhone');
    } on PlatformException {
      // best effort
    }
  }

  static Future<({bool permission, bool enabled})> notificationMirrorStatus() async {
    try {
      final res = await files.invokeMapMethod<String, dynamic>('notificationMirrorStatus') ?? const {};
      return (permission: res['permission'] == true, enabled: res['enabled'] != false);
    } on PlatformException {
      return (permission: false, enabled: false);
    } on MissingPluginException {
      return (permission: false, enabled: false);
    }
  }

  static Future<void> setNotificationMirror(bool enabled) async {
    try {
      await files.invokeMethod<void>('setNotificationMirror', {'enabled': enabled});
    } catch (_) {}
  }

  /// Apps that can show notifications, by name.
  static Future<List<({String package, String name, bool blocked})>> notificationApps() async {
    try {
      final apps = [
        for (final a in jsonMaps(await files.invokeMethod<dynamic>('notificationApps')))
          (package: '${a['package']}', name: '${a['name']}', blocked: a['blocked'] == true),
      ];
      return apps..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  static Future<void> setNotificationAppBlocked(String package, bool blocked) async {
    await files.invokeMethod<void>('setNotificationAppBlocked', {'package': package, 'blocked': blocked});
  }

  static Future<void> setAllowLocalOnlyNotifications(bool enabled) async {
    try {
      await files.invokeMethod<void>('setAllowLocalOnlyNotifications', {'enabled': enabled});
    } catch (_) {}
  }

  static Future<void> clearCaches() async {
    try {
      await files.invokeMethod<void>('clearCaches');
    } catch (_) {}
  }

  /// Whether this Android has its own page for the language of one app (since 13).
  static Future<bool> hasLanguageSettings() async {
    try {
      return await files.invokeMethod<bool>('hasLanguageSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openLanguageSettings() async {
    try {
      await files.invokeMethod<bool>('openLanguageSettings');
    } catch (_) {}
  }

  static Future<void> openNotificationSettings() async {
    try {
      await files.invokeMethod<void>('openNotificationSettings');
    } catch (_) {}
  }

  static Future<bool> replyNotification(String key, String text) async {
    try {
      return await files.invokeMethod<bool>('replyNotification', {'key': key, 'text': text}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> triggerNotificationAction(String key, int index) async {
    try {
      return await files.invokeMethod<bool>('triggerNotificationAction', {'key': key, 'index': index}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> dismissNotification(String key) async {
    try {
      await files.invokeMethod<void>('dismissNotification', {'key': key});
    } catch (_) {}
  }

  /// Opens Android's native speech-to-text sheet and returns the transcribed utterance.
  static Future<String?> voiceRecognize() async {
    try {
      final text = await files.invokeMethod<String>('voiceRecognize');
      return (text != null && text.trim().isNotEmpty) ? text.trim() : null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Launches the 100% FLOSS CameraX + ZXing QR scanner and returns the scanned URI.
  static Future<String?> scanQrCode() async {
    try {
      final raw = await files.invokeMethod<String>('scanQrCode');
      return (raw != null && raw.trim().isNotEmpty) ? raw.trim() : null;
    } on PlatformException catch (e) {
      if (e.code == 'SCAN_ERROR') rethrow;
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Starts streaming live PipeWire desktop audio into Android's low-latency AudioTrack.
  static Future<bool> startDesktopAudio({
    required String baseUrl,
    required String token,
    required String certPin,
    required String shellToken,
    int rate = 48000,
  }) async {
    try {
      return await files.invokeMethod<bool>('startDesktopAudio', {
            'base_url': baseUrl,
            'token': token,
            'pin': certPin,
            'shell_token': shellToken,
            'rate': rate,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopDesktopAudio() async {
    try {
      await files.invokeMethod<void>('stopDesktopAudio');
    } catch (_) {}
  }

  static Future<bool> isDesktopAudioPlaying() async {
    try {
      return await files.invokeMethod<bool>('isDesktopAudioPlaying') ?? false;
    } catch (_) {
      return false;
    }
  }

  static bool _vaultSecure = false;
  static int _secureOverlays = 0;
  static bool _allowScreenshots = false;

  static const _allowScreenshotsKey = 'allow_screenshots';

  /// Whether FLAG_SECURE should currently be set on the activity window.
  ///
  /// Sensitive screens (unlocked Vault, terminal, live desktop view) are protected unless the
  /// user explicitly opted in to screenshots/screen recording in the About sheet.
  @visibleForTesting
  static bool get secureWindowWanted => !_allowScreenshots && (_vaultSecure || _secureOverlays > 0);

  /// User opt-in: allow screenshots & screen recording even on sensitive screens.
  static bool get allowScreenshots => _allowScreenshots;

  static Future<void> _applySecureWindow() async {
    try {
      await files.invokeMethod<void>('setSecureWindow', {'enabled': secureWindowWanted});
    } catch (_) {}
  }

  /// Restores the persisted screenshot opt-in (default: protected).
  static Future<bool> loadAllowScreenshots() async {
    _allowScreenshots = await secureGet(_allowScreenshotsKey) == '1';
    await _applySecureWindow();
    return _allowScreenshots;
  }

  /// Persists the screenshot opt-in and applies it to the window immediately.
  static Future<void> setAllowScreenshots(bool allow) async {
    _allowScreenshots = allow;
    await _applySecureWindow();
    await secureSet(_allowScreenshotsKey, allow ? '1' : '0');
  }

  /// Dynamically toggles Android FLAG_SECURE when Vault is unlocked or sensitive overlays are open.
  static Future<void> setVaultSecure(bool open) {
    _vaultSecure = open;
    return _applySecureWindow();
  }

  static Future<void> pushSecureOverlay() {
    _secureOverlays++;
    return _applySecureWindow();
  }

  static Future<void> popSecureOverlay() {
    if (_secureOverlays > 0) _secureOverlays--;
    return _applySecureWindow();
  }

  static Future<void> clearSecureWindow() {
    _vaultSecure = false;
    _secureOverlays = 0;
    return _applySecureWindow();
  }

  @visibleForTesting
  static void resetSecureWindowForTest() {
    _vaultSecure = false;
    _secureOverlays = 0;
    _allowScreenshots = false;
  }

  /// Values encrypted with a key from the Android keystore.
  static Future<String?> secureGet(String key) async {
    try {
      return await _store.invokeMethod<String>('get', {'key': key});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> secureSet(String key, String? value) async {
    try {
      await _store.invokeMethod<void>('set', {'key': key, 'value': value});
    } on PlatformException {
      // ignore
    } on MissingPluginException {
      // ignore
    }
  }
}
