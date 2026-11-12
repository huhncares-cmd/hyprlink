
import 'package:flutter/services.dart';

/// Thin wrappers around the Android side (MainActivity).
class Native {
  Native._();

  static const MethodChannel files = MethodChannel('dev.matjeschk.hyprlink/files');
  static const MethodChannel _store = MethodChannel('dev.matjeschk.hyprlink/store');

  static Future<({String name, Uint8List bytes})?> pickFile() async {
    final picked = await files.invokeMethod<dynamic>('pickFile');
    if (picked is! Map || picked['bytes'] is! Uint8List) return null;
    return (name: (picked['filename'] ?? 'datei').toString(), bytes: picked['bytes'] as Uint8List);
  }

  static Future<String?> saveToDownloads(String name, Uint8List bytes) {
    return files.invokeMethod<String>('saveToDownloads', {'filename': name, 'bytes': bytes});
  }

  static Future<Map<String, dynamic>> phoneStatus() async {
    try {
      final res = await files.invokeMapMethod<String, dynamic>('getPhoneStatus');
      return res ?? const {};
    } on PlatformException {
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
