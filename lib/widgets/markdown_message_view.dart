import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/hypr_theme.dart';

class MarkdownMessageView extends StatelessWidget {
  final String text;
  final ValueChanged<String>? onRunCommand;

  const MarkdownMessageView({
    super.key,
    required this.text,
    this.onRunCommand,
  });

  @override
  Widget build(BuildContext context) {
    final blocks = _parseBlocks(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < blocks.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _buildBlock(context, blocks[i]),
        ],
      ],
    );
  }

  Future<void> _confirmAndRun(BuildContext context, String command) async {
    final cmd = command.trim();
    if (cmd.isEmpty || onRunCommand == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Run command in desktop shell?'),
        content: SingleChildScrollView(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: HyprTheme.bgBase,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: HyprTheme.borderSubtle),
            ),
            child: SelectableText(
              cmd,
              style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: HyprTheme.textPrimary),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Run')),
        ],
      ),
    );
    if (confirmed == true) onRunCommand!(cmd);
  }

  Widget _buildBlock(BuildContext context, _MdBlock block) {
    switch (block.type) {
      case _MdBlockType.code:
        final isShell = const {
          'sh',
          'bash',
          'zsh',
          'shell',
          'console',
        }.contains(block.lang.toLowerCase());
        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: HyprTheme.bgBase,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HyprTheme.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                color: HyprTheme.bgElevated,
                child: Row(
                  children: [
                    Icon(
                      Icons.terminal_rounded,
                      size: 14,
                      color: HyprTheme.accentCyan,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      block.lang.isEmpty ? 'code' : block.lang,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: HyprTheme.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    if (isShell && onRunCommand != null) ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => _confirmAndRun(context, block.content),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: HyprTheme.accentSoft,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: HyprTheme.accent),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.play_arrow_rounded,
                                size: 13,
                                color: HyprTheme.accentCyan,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                'Run in Shell',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: HyprTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: block.content));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Code copied to clipboard'),
                            duration: Duration(seconds: 1),
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: HyprTheme.bgSurface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: HyprTheme.borderSubtle),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.copy_rounded,
                              size: 12,
                              color: HyprTheme.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Copy',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: HyprTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(10),
                child: SelectableText(
                  block.content,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.2,
                    height: 1.4,
                    color: HyprTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        );

      case _MdBlockType.quote:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: HyprTheme.bgBase.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(8),
            border: Border(
              left: BorderSide(color: HyprTheme.accentCyan, width: 3),
            ),
          ),
          child: _buildRichParagraphs(block.content),
        );

      case _MdBlockType.table:
        return _buildTable(block.tableRows);

      case _MdBlockType.divider:
        return Divider(color: HyprTheme.borderSubtle, height: 12);

      case _MdBlockType.paragraph:
        return _buildRichParagraphs(block.content);
    }
  }

  Widget _buildTable(List<List<String>> rows) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final header = rows.first;
    final body = rows.length > 1 ? rows.sublist(1) : <List<String>>[];
    final colCount = header.length;

    return Container(
      decoration: BoxDecoration(
        color: HyprTheme.bgBase,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HyprTheme.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 36,
          dataRowMinHeight: 32,
          dataRowMaxHeight: 56,
          columnSpacing: 18,
          horizontalMargin: 12,
          headingRowColor: WidgetStateProperty.all(HyprTheme.bgElevated),
          columns: [
            for (int c = 0; c < colCount; c++)
              DataColumn(
                label: Text(
                  header[c],
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HyprTheme.accentCyan,
                  ),
                ),
              ),
          ],
          rows: [
            for (final r in body)
              DataRow(
                cells: [
                  for (int c = 0; c < colCount; c++)
                    DataCell(
                      Text(
                        c < r.length ? r[c] : '',
                        style: TextStyle(
                          fontSize: 12,
                          color: HyprTheme.textPrimary,
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRichParagraphs(String raw) {
    final lines = raw.split('\n');
    final List<Widget> widgets = [];

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        widgets.add(const SizedBox(height: 4));
        continue;
      }

      // Headings
      final hMatch = RegExp(r'^(#{1,6})\s+(.+)$').firstMatch(trimmed);
      if (hMatch != null) {
        final level = hMatch.group(1)!.length;
        final title = hMatch.group(2)!;
        final sizes = [17.0, 15.5, 14.2, 13.5, 13.0, 12.5];
        final size = sizes[(level - 1).clamp(0, sizes.length - 1)];
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 2),
            child: RichText(
              text: TextSpan(
                style: TextStyle(
                  fontSize: size,
                  fontWeight: FontWeight.w700,
                  color: level <= 2
                      ? HyprTheme.textPrimary
                      : HyprTheme.accentCyan,
                ),
                children: _parseInlineSpans(title),
              ),
            ),
          ),
        );
        continue;
      }

      // Task list item
      final taskMatch = RegExp(r'^[-*+]\s+\[([ xX])\]\s+(.+)$')
          .firstMatch(trimmed);
      if (taskMatch != null) {
        final checked = taskMatch.group(1)!.toLowerCase() == 'x';
        final itemText = taskMatch.group(2)!;
        widgets.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  checked
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 16,
                  color: checked ? HyprTheme.success : HyprTheme.textMuted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.38,
                        color: HyprTheme.textPrimary,
                      ),
                      children: _parseInlineSpans(itemText),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      // Bullet list item
      final ulMatch = RegExp(r'^(\s*)[-*+]\s+(.+)$').firstMatch(line);
      if (ulMatch != null) {
        final indent = ((ulMatch.group(1)?.length ?? 0) ~/ 2).clamp(0, 4);
        final itemText = ulMatch.group(2)!;
        widgets.add(
          Padding(
            padding: EdgeInsets.only(
              left: indent * 12.0,
              top: 1.5,
              bottom: 1.5,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '• ',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: HyprTheme.accent,
                  ),
                ),
                Expanded(
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.38,
                        color: HyprTheme.textPrimary,
                      ),
                      children: _parseInlineSpans(itemText),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      // Numbered list item
      final olMatch = RegExp(r'^(\s*)(\d+)[.)]\s+(.+)$').firstMatch(line);
      if (olMatch != null) {
        final indent = ((olMatch.group(1)?.length ?? 0) ~/ 2).clamp(0, 4);
        final numStr = olMatch.group(2)!;
        final itemText = olMatch.group(3)!;
        widgets.add(
          Padding(
            padding: EdgeInsets.only(
              left: indent * 12.0,
              top: 1.5,
              bottom: 1.5,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$numStr. ',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: HyprTheme.accent,
                  ),
                ),
                Expanded(
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.38,
                        color: HyprTheme.textPrimary,
                      ),
                      children: _parseInlineSpans(itemText),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      widgets.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 1.5),
          child: SelectableText.rich(
            TextSpan(
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: HyprTheme.textPrimary,
              ),
              children: _parseInlineSpans(line),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }

  List<InlineSpan> _parseInlineSpans(String input) {
    final List<InlineSpan> spans = [];
    final pattern = RegExp(
      r'(`[^`]+`|\*\*[^*]+\*\*|\[[^\]]+\]\([^)]+\)|\*[^*]+\*)',
    );
    int lastEnd = 0;

    for (final match in pattern.allMatches(input)) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: input.substring(lastEnd, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('`') && token.endsWith('`') && token.length >= 2) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.3,
              color: HyprTheme.accentCyan,
              backgroundColor: HyprTheme.bgBase,
            ),
          ),
        );
      } else if (token.startsWith('**') &&
          token.endsWith('**') &&
          token.length >= 4) {
        spans.add(
          TextSpan(
            text: token.substring(2, token.length - 2),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: HyprTheme.textPrimary,
            ),
          ),
        );
      } else if (token.startsWith('[') && token.contains('](')) {
        final idx = token.indexOf('](');
        final label = token.substring(1, idx);
        final url = token.substring(idx + 2, token.length - 1);
        spans.add(
          TextSpan(
            text: '$label ($url)',
            style: TextStyle(
              color: HyprTheme.accent,
              decoration: TextDecoration.underline,
            ),
          ),
        );
      } else if (token.startsWith('*') &&
          token.endsWith('*') &&
          token.length >= 2) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: HyprTheme.textSecondary,
            ),
          ),
        );
      } else {
        spans.add(TextSpan(text: token));
      }
      lastEnd = match.end;
    }

    if (lastEnd < input.length) {
      spans.add(TextSpan(text: input.substring(lastEnd)));
    }
    return spans;
  }

  List<_MdBlock> _parseBlocks(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final List<_MdBlock> blocks = [];
    final List<String> paraBuffer = [];

    void flushPara() {
      if (paraBuffer.isNotEmpty) {
        final joined = paraBuffer.join('\n').trim();
        if (joined.isNotEmpty) {
          blocks.add(_MdBlock(type: _MdBlockType.paragraph, content: joined));
        }
        paraBuffer.clear();
      }
    }

    int i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      // Code fence
      final fenceMatch = RegExp(r'^(`{3,}|~{3,})\s*([^\s`~]*)')
          .firstMatch(trimmed);
      if (fenceMatch != null) {
        flushPara();
        final fence = fenceMatch.group(1)!;
        final lang = fenceMatch.group(2) ?? '';
        final codeLines = <String>[];
        i++;
        while (i < lines.length) {
          if (lines[i].trim().startsWith(fence)) {
            i++;
            break;
          }
          codeLines.add(lines[i]);
          i++;
        }
        blocks.add(
          _MdBlock(
            type: _MdBlockType.code,
            lang: lang,
            content: codeLines.join('\n'),
          ),
        );
        continue;
      }

      // Markdown table
      if (line.contains('|') &&
          i + 1 < lines.length &&
          _isTableSep(lines[i + 1])) {
        flushPara();
        final List<List<String>> rows = [_splitCells(line)];
        i += 2;
        while (i < lines.length &&
            lines[i].trim().isNotEmpty &&
            lines[i].contains('|')) {
          if (!_isTableSep(lines[i])) {
            rows.add(_splitCells(lines[i]));
          }
          i++;
        }
        blocks.add(_MdBlock(type: _MdBlockType.table, tableRows: rows));
        continue;
      }

      // Horizontal rule
      if (RegExp(r'^(\*{3,}|-{3,}|_{3,})$').hasMatch(trimmed)) {
        flushPara();
        blocks.add(const _MdBlock(type: _MdBlockType.divider));
        i++;
        continue;
      }

      // Blockquote
      if (trimmed.startsWith('>')) {
        flushPara();
        final qLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          qLines.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
          i++;
        }
        blocks.add(
          _MdBlock(type: _MdBlockType.quote, content: qLines.join('\n')),
        );
        continue;
      }

      paraBuffer.add(line);
      i++;
    }

    flushPara();
    return blocks;
  }

  bool _isTableSep(String line) {
    final t = line.trim();
    return t.contains('|') &&
        RegExp(r'^\|?(?:\s*:?-+:?\s*\|)+\s*:?-+:?\s*\|?$').hasMatch(t);
  }

  List<String> _splitCells(String line) {
    var s = line.trim();
    if (s.startsWith('|')) s = s.substring(1);
    if (s.endsWith('|')) s = s.substring(0, s.length - 1);
    return s.split('|').map((c) => c.trim()).toList();
  }
}

enum _MdBlockType { paragraph, code, quote, table, divider }

class _MdBlock {
  final _MdBlockType type;
  final String content;
  final String lang;
  final List<List<String>> tableRows;

  const _MdBlock({
    required this.type,
    this.content = '',
    this.lang = '',
    this.tableRows = const [],
  });
}
