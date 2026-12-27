import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Confirmation bottom sheet for Android Share Sheet payloads (text, URLs, or files).
///
/// Shares go through the desktop's `files` module, which sits behind the Vault by default.
/// Swiping the app away drops the Vault token, so the sheet offers the biometric unlock
/// itself instead of failing.
class ShareToDesktopSheet extends StatefulWidget {
  final AppState state;
  final String text;
  final String subject;
  final String? filename;
  final Uint8List? bytes;

  const ShareToDesktopSheet({
    super.key,
    required this.state,
    required this.text,
    required this.subject,
    this.filename,
    this.bytes,
  });

  static void showFromPayload(BuildContext context, AppState state, Map<dynamic, dynamic> payload) {
    final text = (payload['text'] ?? '').toString().trim();
    final subject = (payload['subject'] ?? '').toString().trim();
    final filename = payload['filename']?.toString();
    final raw = payload['bytes'];
    final bytes = raw is Uint8List ? raw : (raw is List ? Uint8List.fromList(raw.cast<int>()) : null);
    if (text.isEmpty && bytes == null) return;

    show(context, state, text: text, subject: subject, filename: filename, bytes: bytes);
  }

  static Future<void> show(BuildContext context, AppState state, {String text = '', String subject = '', String? filename, Uint8List? bytes}) =>
      showSheet<void>(context, (_) => ShareToDesktopSheet(state: state, text: text, subject: subject, filename: filename, bytes: bytes));

  @override
  State<ShareToDesktopSheet> createState() => _ShareToDesktopSheetState();
}

class _ShareToDesktopSheetState extends State<ShareToDesktopSheet> {
  late bool _open = RegExp(r'https?://\S+').hasMatch(widget.text);
  bool _sending = false;
  String _progress = '';
  String _error = '';

  /// Whether the Send button will ask for the fingerprint first; refined once the desktop's
  /// Vault policy is known (the app may have just been cold-started by this share).
  late bool _needsVault = !widget.state.vaultOpen && widget.state.moduleRequiresVault('files');

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    s.shareNeedsVault().then((needs) {
      if (mounted && !_sending) setState(() => _needsVault = needs);
    });
  }

  Future<Map<String, dynamic>> _upload() => s.api.shareToDesktop(
        text: widget.text,
        subject: widget.subject,
        filename: widget.filename,
        bytes: widget.bytes,
        open: _open,
      );

  static bool _vaultRejected(Map<String, dynamic> res) => res['_status'] == 403 && res['requires_vault'] == true;

  /// Runs the biometric prompt; returns false (and shows why) when the Vault stayed locked.
  Future<bool> _unlock() async {
    setState(() => _progress = tr('Waiting for your fingerprint…'));
    final error = await s.unlockVaultWithBiometrics();
    if (error == null) return true;
    if (mounted) {
      setState(() {
        _sending = false;
        _progress = '';
        _error = error;
      });
    }
    return false;
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _error = '';
    });
    if (await s.shareNeedsVault() && !await _unlock()) return;
    if (!mounted) return;
    setState(() => _progress = tr('Sending…'));
    var res = await _upload();
    if (_vaultRejected(res) && mounted) {
      // The desktop locked the Vault in the meantime (idle timeout or locked from the tray).
      s.setVault(false, triggerRefresh: false);
      if (!await _unlock() || !mounted) return;
      setState(() => _progress = tr('Sending…'));
      res = await _upload();
    }
    if (!mounted) return;
    if (res['ok'] != true) {
      setState(() {
        _sending = false;
        _progress = '';
        _needsVault = !s.vaultOpen && s.moduleRequiresVault('files');
        _error = (res['error'] ?? tr("Couldn't send")).toString();
      });
      return;
    }
    toast(context, tr('Sent to the PC'));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final host = s.api.hostname;
    return SheetBody(title: host.isEmpty ? tr('Send to your PC') : tr('Send to {host}', {'host': host}), children: [
      Group([
        if (widget.text.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(18),
            child: Text(widget.text, maxLines: 5, overflow: TextOverflow.ellipsis, style: flex(15.5, h: 1.4, color: context.c.onSurface)),
          ),
        if (widget.bytes != null) GroupRow(widget.filename ?? tr('File'), sub: formatBytes(widget.bytes!.length), icon: Icons.insert_drive_file_rounded),
        ToggleRow(tr('Open on PC'), sub: widget.bytes != null ? tr('Always saved to Downloads as well') : null, value: _open, onChanged: (v) => setState(() => _open = v)),
      ]),
      const Gap(16),
      Pill.main(
        _sending ? _progress : (_needsVault ? tr('Unlock and send') : tr('Send')),
        icon: _needsVault ? Icons.fingerprint_rounded : Icons.send_rounded,
        height: 56,
        size: 16,
        busy: _sending,
        onTap: _sending ? null : _send,
      ),
      if (_error.isNotEmpty) ...[const Gap(10), Notice(_error)],
    ]);
  }
}
