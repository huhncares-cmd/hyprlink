import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import 'session_store.dart';

/// Thrown when the biometric prompt fails or a keystore key became invalid.
class DeviceKeyException implements Exception {
  final String message;
  final bool invalidated;

  const DeviceKeyException(this.message, {this.invalidated = false});

  @override
  String toString() => message;
}

class DeviceKeyStatus {
  /// Fingerprint or screen lock is set up, so a biometric Vault Key can be used.
  final bool available;

  /// Both Device Key and Vault Key exist and the desktop approved this device.
  final bool paired;

  final bool hasDeviceKey;
  final bool hasVaultKey;

  /// Paired, but Android deleted the Vault Key, or the PC has not allowed the new one yet.
  final bool needsVaultKey;

  /// Detected Android Keystore security level: 'strongbox', 'trusted_environment', 'software', or 'unknown'.
  final String deviceKeyHw;
  final String vaultKeyHw;

  const DeviceKeyStatus({
    this.available = false,
    this.paired = false,
    this.hasDeviceKey = false,
    this.hasVaultKey = false,
    this.needsVaultKey = false,
    this.deviceKeyHw = 'unknown',
    this.vaultKeyHw = 'unknown',
  });

  String get securityBadge {
    switch (vaultKeyHw) {
      case 'strongbox':
        return tr('Security chip (StrongBox)');
      case 'trusted_environment':
      case 'tee':
        return tr('Secure hardware (TEE)');
      case 'software':
        return tr('Software only');
      default:
        return '';
    }
  }
}

class GeneratedKeyPairSet {
  final String devicePublicKey;
  final String vaultPublicKey;
  final String deviceKeyHw;
  final String vaultKeyHw;

  const GeneratedKeyPairSet({
    required this.devicePublicKey,
    required this.vaultPublicKey,
    required this.deviceKeyHw,
    required this.vaultKeyHw,
  });
}

/// Two-key Android Keystore bridge for HyprLink:
/// * Device Key — EC P-256 non-biometric key authenticating regular connections & reconnects.
/// * Vault Key  — Separate EC P-256 key strictly bound to BiometricPrompt for Vault unlocks.
///
/// Every paired PC has its own two keys. [StoredSession.slot] says which ones.
class DeviceKey {
  DeviceKey._();

  static const MethodChannel _channel = MethodChannel('dev.matjeschk.hyprlink/vault');

  /// Bumped whenever pairing changes so every Vault gate refreshes.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static Future<DeviceKeyStatus> status(String slot) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('status', {'slot': slot});
      return DeviceKeyStatus(
        available: res?['available'] == true,
        paired: res?['paired'] == true,
        hasDeviceKey: res?['hasDeviceKey'] == true,
        hasVaultKey: res?['hasVaultKey'] == true,
        needsVaultKey: res?['needsVaultKey'] == true,
        deviceKeyHw: (res?['deviceKeyHw'] ?? 'unknown').toString(),
        vaultKeyHw: (res?['vaultKeyHw'] ?? 'unknown').toString(),
      );
    } on PlatformException {
      return const DeviceKeyStatus();
    } on MissingPluginException {
      return const DeviceKeyStatus();
    }
  }

  static Future<String> deviceId(String slot) async {
    try {
      return await _channel.invokeMethod<String>('deviceId', {'slot': slot}) ?? '';
    } on PlatformException {
      return '';
    }
  }

  static Future<void> setDeviceId(String slot, String id) async {
    await _channel.invokeMethod<void>('setDeviceId', {'slot': slot, 'device_id': id});
    changes.value++;
  }

  /// Generates independent Device Key and Biometric Vault Key pairs in Android Keystore.
  static Future<GeneratedKeyPairSet> createKeyPairSet(String slot) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('createKeyPairSet', {'slot': slot});
      if (res == null) throw DeviceKeyException(tr("Couldn't create the keys on this phone."));
      return GeneratedKeyPairSet(
        devicePublicKey: (res['device_public_key'] ?? '').toString(),
        vaultPublicKey: (res['vault_public_key'] ?? '').toString(),
        deviceKeyHw: (res['device_key_hw'] ?? 'unknown').toString(),
        vaultKeyHw: (res['vault_key_hw'] ?? 'unknown').toString(),
      );
    } on PlatformException catch (e) {
      throw _map(e);
    }
  }

  /// The way of signing that this app and the PC both know. It goes back with the signature.
  static int signatureVersion(Map<String, dynamic> challenge) => (challenge['signature_version'] is num ? challenge['signature_version'] as num : 1) >= 2 ? 2 : 1;

  /// What Android needs to sign: from version 2 on, the answer only fits the PC of this [pc].
  static Map<String, Object> _toSign(Map<String, dynamic> challenge, StoredSession pc) =>
      {'slot': pc.slot, 'nonce': '${challenge['nonce']}', 'version': signatureVersion(challenge), 'pin': pc.certPin};

  /// Signs a device-auth challenge with the non-biometric Device Key.
  static Future<String> signDevice(Map<String, dynamic> challenge, StoredSession pc) async {
    try {
      return await _channel.invokeMethod<String>('signDevice', _toSign(challenge, pc)) ?? '';
    } on PlatformException catch (e) {
      throw _map(e);
    }
  }

  /// Signs a Vault challenge with the biometric-bound Vault Key. Returns null if cancelled.
  static Future<String?> signVault(Map<String, dynamic> challenge, StoredSession pc) async {
    try {
      return await _channel.invokeMethod<String>('signVault', _toSign(challenge, pc));
    } on PlatformException catch (e) {
      if (e.code == 'CANCELLED') return null;
      if (e.code == 'INVALIDATED') {
        changes.value++;
        throw DeviceKeyException(tr('The screen lock of this phone was changed. Unlock the Vault once in the app, and allow it on the PC.'));
      }
      throw _map(e);
    }
  }

  /// A new Vault Key for a phone that stays paired. [vaultKeyAllowed] says that the PC took it.
  static Future<GeneratedKeyPairSet> createVaultKey(String slot) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('createVaultKey', {'slot': slot}) ?? const {};
      return GeneratedKeyPairSet(
        devicePublicKey: '${res['device_public_key'] ?? ''}',
        vaultPublicKey: '${res['vault_public_key'] ?? ''}',
        deviceKeyHw: '',
        vaultKeyHw: '${res['vault_key_hw'] ?? 'unknown'}',
      );
    } on PlatformException catch (e) {
      throw _map(e);
    }
  }

  static Future<void> vaultKeyAllowed(String slot) async {
    await _channel.invokeMethod<void>('vaultKeyAllowed', {'slot': slot});
    changes.value++;
  }

  static Future<void> clear(String slot) async {
    try {
      await _channel.invokeMethod<void>('clear', {'slot': slot});
    } on PlatformException {
      // nothing stored
    }
    changes.value++;
  }

  static DeviceKeyException _map(PlatformException e) {
    if (e.code == 'INVALIDATED' || e.code == 'NOT_PAIRED') {
      return DeviceKeyException(tr('Pair this phone with the PC again.'), invalidated: true);
    }
    return DeviceKeyException(e.message ?? tr('Fingerprint or screen lock not available'));
  }
}
