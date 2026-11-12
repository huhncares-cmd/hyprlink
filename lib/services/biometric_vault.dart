import 'package:flutter/services.dart';

/// Thrown when the biometric prompt fails or the stored key became invalid.
class BiometricVaultException implements Exception {
  final String message;
  final bool invalidated;

  const BiometricVaultException(this.message, {this.invalidated = false});

  @override
  String toString() => message;
}

class BiometricVaultStatus {
  final bool available;
  final bool enrolled;

  const BiometricVaultStatus({this.available = false, this.enrolled = false});
}

class VaultDeviceCredential {
  final String deviceId;
  final String secret;

  const VaultDeviceCredential(this.deviceId, this.secret);
}

/// Stores the desktop vault's per-device unlock secret in the Android Keystore.
///
/// The AES key is bound to strong biometrics, so the secret can only be
/// decrypted right after a successful fingerprint/face prompt. The Linux
/// password and the SSH key are never stored for this.
class BiometricVault {
  BiometricVault._();

  static const MethodChannel _channel = MethodChannel('dev.matjeschk.hyprlink/vault');

  static Future<BiometricVaultStatus> status() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('status');
      return BiometricVaultStatus(
        available: res?['available'] == true,
        enrolled: res?['enrolled'] == true,
      );
    } on PlatformException {
      return const BiometricVaultStatus();
    } on MissingPluginException {
      return const BiometricVaultStatus();
    }
  }

  static Future<String> storedDeviceId() async {
    try {
      return await _channel.invokeMethod<String>('deviceId') ?? '';
    } on PlatformException {
      return '';
    }
  }

  static Future<void> store({required String deviceId, required String secret}) async {
    try {
      await _channel.invokeMethod<void>('store', {'device_id': deviceId, 'secret': secret});
    } on PlatformException catch (e) {
      throw _map(e);
    }
  }

  /// Shows the biometric prompt. Returns null when the user cancelled.
  static Future<VaultDeviceCredential?> unlock() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('unlock');
      if (res == null) return null;
      return VaultDeviceCredential(
        (res['device_id'] ?? '').toString(),
        (res['secret'] ?? '').toString(),
      );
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
  }

  static BiometricVaultException _map(PlatformException e) {
    if (e.code == 'INVALIDATED') {
      return const BiometricVaultException(
        'Biometrie wurde geändert – Schnell-Entsperrung bitte neu einrichten.',
        invalidated: true,
      );
    }
    return BiometricVaultException(e.message ?? 'Biometrie nicht verfügbar');
  }
}
