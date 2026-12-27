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
  }) async {
    try {
      await _channel.invokeMethod<void>('start', {
        'base_url': baseUrl,
        'token': token,
        'pin': pin,
        'host': host,
        'known_urls': knownUrls,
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
  static Future<bool> listenForOpen(void Function() onOpen) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openMedia') onOpen();
    });
    try {
      return await _channel.invokeMethod<bool>('consumeOpenMedia') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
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

  /// Whether the background service also looks for the PC on mobile data (through a VPN).
  static Future<bool> isSyncOnMobile() async {
    try {
      return await _channel.invokeMethod<bool>('isSyncOnMobile') ?? true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  static Future<void> setSyncOnMobile(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setSyncOnMobile', {'enabled': enabled});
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
