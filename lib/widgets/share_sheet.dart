import 'dart:typed_data';

import 'package:flutter/material.dart';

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

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ShareToDesktopSheet(
        state: state,
        text: text,
        subject: subject,
        filename: filename,
        bytes: bytes,
      ),
    );
  }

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
    setState(() => _progress = 'Unlocking Vault…');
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
    setState(() => _progress = 'Sending…');
    var res = await _upload();
    if (_vaultRejected(res) && mounted) {
      // The desktop locked the Vault in the meantime (idle timeout or locked from the tray).
      s.setVault(false, triggerRefresh: false);
      if (!await _unlock() || !mounted) return;
      setState(() => _progress = 'Sending…');
      res = await _upload();
    }
    if (!mounted) return;
    if (res['ok'] != true) {
      setState(() {
        _sending = false;
        _progress = '';
        _needsVault = !s.vaultOpen && s.moduleRequiresVault('files');
        _error = (res['error'] ?? 'Send failed').toString();
      });
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text('Sent to PC')));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Send to ${s.api.hostname}',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary),
          ),
          const SizedBox(height: 10),
          if (widget.text.isNotEmpty)
            Text(widget.text, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(color: HyprTheme.textSecondary)),
          if (widget.bytes != null)
            Text('${widget.filename ?? 'File'} · ${formatBytes(widget.bytes!.length)}',
                style: TextStyle(color: HyprTheme.textSecondary)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Open on PC'),
            value: _open,
            onChanged: (v) => setState(() => _open = v),
          ),
          FilledButton.icon(
            onPressed: _sending ? null : _send,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: _sending
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(_needsVault ? Icons.fingerprint_rounded : Icons.send_rounded),
            label: Text(_sending ? _progress : (_needsVault ? 'Unlock & Send' : 'Send')),
          ),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_error, style: TextStyle(fontSize: 12.5, height: 1.35, color: HyprTheme.danger)),
            ),
        ],
      ),
    );
  }
}
