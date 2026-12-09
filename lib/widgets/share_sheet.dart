import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Confirmation bottom sheet for Android Share Sheet payloads (text, URLs, or files).
class ShareToDesktopSheet extends StatefulWidget {
  final HyprApiClient api;
  final String text;
  final String subject;
  final String? filename;
  final Uint8List? bytes;

  const ShareToDesktopSheet({
    super.key,
    required this.api,
    required this.text,
    required this.subject,
    this.filename,
    this.bytes,
  });

  static void showFromPayload(BuildContext context, HyprApiClient api, Map<dynamic, dynamic> payload) {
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
        api: api,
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

  Future<void> _send() async {
    setState(() => _sending = true);
    final res = await widget.api.shareToDesktop(
      text: widget.text,
      subject: widget.subject,
      filename: widget.filename,
      bytes: widget.bytes,
      open: _open,
    );
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(res['ok'] == true ? 'Sent to PC' : 'Send failed')));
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
            'Send to ${widget.api.hostname}',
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
          FilledButton(
            onPressed: _sending ? null : _send,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: Text(_sending ? 'Sending…' : 'Send'),
          ),
        ],
      ),
    );
  }
}
