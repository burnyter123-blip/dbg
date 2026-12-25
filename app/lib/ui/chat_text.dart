import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'icons.dart';
import 'scope.dart';
import 'theme.dart';

/// What a model wrote. Models are asked for plain text, but most of them use
/// some Markdown anyway: code, bold words, headings and lists.
class ChatText extends StatelessWidget {
  const ChatText(this.text, {super.key});

  final String text;

  static final _fence = RegExp(r'^\s*```');
  static final _heading = RegExp(r'^#{1,6}\s+(.*)$');
  static final _bullet = RegExp(r'^(\s*)[*-]\s+(.*)$');
  static final _inline = RegExp(r'`([^`\n]+)`|\*\*([^*\n]+)\*\*');

  @override
  Widget build(BuildContext context) {
    final blocks = <Widget>[];
    var lines = <String>[];
    var isCode = false;
    void close() {
      final block = lines.join('\n');
      lines = [];
      if (isCode) {
        blocks.add(_Code(block));
      } else if (block.trim().isNotEmpty) {
        blocks.add(_words(context, block.trim()));
      }
    }

    for (final line in text.trim().split('\n')) {
      if (_fence.hasMatch(line)) {
        close();
        isCode = !isCode;
      } else {
        lines.add(line);
      }
    }
    // The end of a block that is still being written.
    close();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: blocks,
    );
  }

  Widget _words(BuildContext context, String block) {
    final style = context.text.bodyLarge!.copyWith(height: 1.45);
    return SelectableText.rich(
      TextSpan(
        style: style,
        children: [
          for (final (index, line) in block.split('\n').indexed) ...[
            if (index > 0) const TextSpan(text: '\n'),
            if (_heading.firstMatch(line) case final match?)
              TextSpan(
                text: match[1]!.replaceAll('**', ''),
                style: const TextStyle(fontWeight: FontWeight.w600),
              )
            else if (_bullet.firstMatch(line) case final match?)
              TextSpan(
                children: [
                  TextSpan(text: '${match[1]}• '),
                  ..._spans(context, match[2]!),
                ],
              )
            else
              ..._spans(context, line),
          ],
        ],
      ),
    );
  }

  static Iterable<TextSpan> _spans(BuildContext context, String line) sync* {
    var end = 0;
    for (final match in _inline.allMatches(line)) {
      if (match.start > end) {
        yield TextSpan(text: line.substring(end, match.start));
      }
      yield match[1] != null
          ? TextSpan(
              text: match[1],
              style: monospace.copyWith(
                fontSize: context.isTouch ? 14.5 : 13.5,
                backgroundColor: context.palette.fill,
              ),
            )
          : TextSpan(
              text: match[2],
              style: const TextStyle(fontWeight: FontWeight.w600),
            );
      end = match.end;
    }
    if (end < line.length) yield TextSpan(text: line.substring(end));
  }
}

class _Code extends StatelessWidget {
  const _Code(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: context.palette.fill,
      borderRadius: BorderRadius.circular(14),
      border: context.palette.outline,
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 0, 12),
            child: SelectableText(
              text,
              style: monospace.copyWith(
                fontSize: 13,
                color: context.palette.ink,
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Copy',
          icon: const Icon(Lucide.copy),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            showMessage(context, 'Copied.');
          },
        ),
      ],
    ),
  );
}
