import 'package:flutter/services.dart';

/// Controls the native foreground service that mirrors the desktop's media
/// player as an Android media notification.
class DesktopMediaNotification {
  DesktopMediaNotification._();

  static const MethodChannel _channel = MethodChannel('dev.matjeschk.hyprlink/media');

  static Future<void> start({
    required String baseUrl,
    required String token,
    String pin = '',
    String host = '',
    List<String> knownUrls = const [],
    String slot = '',
  }) async {
    try {
      await _channel.invokeMethod<void>('start', {
        'base_url': baseUrl,
        'token': token,
        'pin': pin,
        'host': host,
        'known_urls': knownUrls,
        'slot': slot,
      });
    } on PlatformException {
      // Service is optional; the app works without it.
    } on MissingPluginException {
      // Non-Android platforms.
    }
  }

  static Future<void> stop({bool forgetToken = false}) async {
    try {
      await _channel.invokeMethod<void>('stop', {'forget': forgetToken});
    } on PlatformException {
      // ignore
    } on MissingPluginException {
      // ignore
    }
  }

  /// Forwards the active, time-limited Vault token strictly in memory to native background
  /// services (media & notification listener) and clears it immediately when Vault locks.
  static Future<void> syncVaultToken(String vaultToken) async {
    try {
      await _channel.invokeMethod<void>('setVaultToken', {'vault_token': vaultToken});
    } on PlatformException {
      // ignore
    } on MissingPluginException {
      // ignore
    }
  }

  /// Called when the user taps the media notification while the app runs; also returns
  /// whether the app was cold-started from that notification.
  static Future<bool> listenForOpen(void Function() onOpen, {void Function()? onPush}) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openMedia') onOpen();
      if (call.method == 'pushWaiting') onPush?.call();
    });
    try {
      return await _channel.invokeMethod<bool>('consumeOpenMedia') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Whether the app has to ask the PC itself while it is in the background. The background service
  /// normally tells it when something is waiting, unless it is off or the PC is an older one.
  static Future<bool> appHasToAsk() async {
    try {
      return await _channel.invokeMethod<bool>('appHasToAsk') ?? true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  static void clearOpenListener() {
    _channel.setMethodCallHandler(null);
  }

  static Future<bool> isEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isEnabled') ?? true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Whether the background service also runs outside of Wi-Fi.
  static Future<bool> isAlwaysRun() async {
    try {
      return await _channel.invokeMethod<bool>('isAlwaysRun') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> setAlwaysRun(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setAlwaysRun', {'enabled': enabled});
    } on PlatformException {
      // ignore
    } on MissingPluginException {
      // ignore
    }
  }

  static Future<void> setEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setEnabled', {'enabled': enabled});
    } on PlatformException {
      // ignore
    } on MissingPluginException {
      // ignore
    }
  }
}
