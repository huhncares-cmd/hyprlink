import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Thrown when the prompt fails or the device key became invalid.
class DeviceKeyException implements Exception {
  final String message;
  final bool invalidated;

  const DeviceKeyException(this.message, {this.invalidated = false});

  @override
  String toString() => message;
}

class DeviceKeyStatus {
  /// Fingerprint or screen lock is set up, so a protected key can be used.
  final bool available;

  /// A key exists and the desktop approved it (device id stored).
  final bool paired;

  const DeviceKeyStatus({this.available = false, this.paired = false});
}

/// Hardware-backed EC P-256 key in the Android Keystore that unlocks the desktop vault.
///
/// The private key never leaves the phone and signs only after fingerprint / screen lock.
/// The desktop learns the public key during pairing and verifies signatures over random
/// challenges, so no password, SSH key or shared secret is involved.
class DeviceKey {
  DeviceKey._();

  static const MethodChannel _channel = MethodChannel('dev.matjeschk.hyprlink/vault');

  /// Bumped whenever pairing changes, so every vault gate refreshes.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static Future<DeviceKeyStatus> status() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('status');
      return DeviceKeyStatus(available: res?['available'] == true, paired: res?['paired'] == true);
    } on PlatformException {
      return const DeviceKeyStatus();
    } on MissingPluginException {
      return const DeviceKeyStatus();
    }
  }

  static Future<String> deviceId() async {
    try {
      return await _channel.invokeMethod<String>('deviceId') ?? '';
    } on PlatformException {
      return '';
    }
  }

  static Future<void> setDeviceId(String id) async {
    await _channel.invokeMethod<void>('setDeviceId', {'device_id': id});
    changes.value++;
  }

  /// Creates a new key pair (dropping any old one) and returns the public key, base64 SPKI.
  static Future<String> createKey() async {
    try {
      return await _channel.invokeMethod<String>('createKey') ?? '';
    } on PlatformException catch (e) {
      throw _map(e);
    }
  }

  /// Signs the challenge after the system prompt. Returns null when the user cancelled.
  static Future<String?> sign(String nonce) async {
    try {
      return await _channel.invokeMethod<String>('sign', {'nonce': nonce});
    } on PlatformException catch (e) {
      if (e.code == 'CANCELLED') return null;
      throw _map(e);
    }
  }

  static Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clear');
    } on PlatformException {
      // nothing stored
    }
    changes.value++;
  }

  static DeviceKeyException _map(PlatformException e) {
    if (e.code == 'INVALIDATED' || e.code == 'NOT_PAIRED') {
      return const DeviceKeyException('Der Geräteschlüssel ist nicht mehr gültig – bitte neu koppeln.', invalidated: true);
    }
    return DeviceKeyException(e.message ?? 'Fingerabdruck / Displaysperre nicht verfügbar');
  }
}
