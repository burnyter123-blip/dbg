import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../assistant/conversation.dart';
import 'activity_page.dart';
import 'common.dart';
import 'theme.dart';
import 'tool_text.dart';

/// Chat with Claude, which works on the client through the same tools.
class AssistantPage extends StatelessWidget {
  const AssistantPage({super.key, required this.openSettings});

  final VoidCallback openSettings;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([state.settings, state.conversation]),
      builder: (context, _) {
        if (state.settings.apiKey == null) {
          return Missing(
            'The assistant needs a Claude API key. What it does on the client, '
            'and the output it reads there, is sent to the Claude API.',
            action: FilledButton(
              onPressed: openSettings,
              child: const Text('Enter the API key'),
            ),
          );
        }
        final chat = _Chat(
          // Global: the chat moves when a rotated tablet gets a second column.
          key: GlobalObjectKey(state.conversation),
          conversation: state.conversation,
        );
        if (MediaQuery.sizeOf(context).width < 1100) return chat;
        return Row(
          children: [
            Expanded(child: chat),
            const VerticalDivider(),
            SizedBox(
              width: 340,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                    child: Text('Activity', style: context.text.titleSmall),
                  ),
                  const Divider(),
                  const Expanded(child: ActivityList()),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Chat extends StatefulWidget {
  const _Chat({super.key, required this.conversation});

  final Conversation conversation;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  final _input = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _onKey);

  /// Whether Shift was held when Enter went down.
  bool _newLine = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyUpEvent && event.logicalKey == LogicalKeyboardKey.enter) {
      _newLine = HardwareKeyboard.instance.isShiftPressed;
    }
    return KeyEventResult.ignored;
  }

  /// Enter sends, Shift+Enter starts a new line. Decided on the text and not on
  /// the key, which would overtake the characters typed just before it.
  late final _enterSends = TextInputFormatter.withFunction((before, after) {
    final position = after.selection.baseOffset;
    final isEnter =
        after.text.length == before.text.length + 1 &&
        position > 0 &&
        after.text[position - 1] == '\n';
    if (!isEnter || _newLine) return after;
    scheduleMicrotask(_send);
    return before;
  });

  void _send() {
    if (!mounted) return;
    final text = _input.text.trim();
    if (text.isEmpty || widget.conversation.isRunning) return;
    _input.clear();
    // The answer needs the room of the on-screen keyboard.
    if (context.isPhone) _focus.unfocus();
    AppScope.read(context).say(text);
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final conversation = widget.conversation;
    final items = conversation.items;
    return LayoutBuilder(
      builder: (context, size) =>
          _build(context, state, conversation, items, size.maxHeight),
    );
  }

  Widget _build(
    BuildContext context,
    AppState state,
    Conversation conversation,
    List<ChatItem> items,
    double height,
  ) {
    return Column(
      children: [
        Expanded(
          child: items.isEmpty
              ? Missing(
                  state.agent == null
                      ? 'No agent is connected yet. The assistant can still '
                            'start it and use the keyboard and mouse.'
                      : 'Describe the problem on ${state.agent!.name}. You see '
                            'every command as it runs and can stop at any '
                            'time.',
                )
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  itemCount: items.length,
                  itemBuilder: (context, index) => Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: _ItemView(item: items[items.length - 1 - index]),
                    ),
                  ),
                ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: _focus,
                  // On-screen keyboards have no Shift+Enter; Send is close.
                  inputFormatters: [if (!context.isPhone) _enterSends],
                  minLines: 1,
                  maxLines: (height ~/ 50).clamp(1, 6),
                  decoration: const InputDecoration(
                    hintText: 'What should be done on the client?',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (conversation.isRunning)
                FilledButton(
                  onPressed: conversation.stop,
                  style: FilledButton.styleFrom(
                    backgroundColor: context.states.bad,
                    foregroundColor: context.colors.onError,
                  ),
                  child: const Text('Stop'),
                )
              else
                FilledButton(onPressed: _send, child: const Text('Send')),
            ],
          ),
        ),
        // Not above an on-screen keyboard in landscape.
        if (height > 200)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    conversation.isRunning
                        ? '${state.settings.model.name} is working'
                        : state.settings.model.name,
                    style: context.text.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: items.isEmpty ? null : state.newConversation,
                  child: const Text('New chat'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ItemView extends StatelessWidget {
  const _ItemView({required this.item});

  final ChatItem item;

  @override
  Widget build(BuildContext context) => switch (item) {
    OperatorMessage(:final text) => Container(
      margin: const EdgeInsets.only(top: 10, bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: context.colors.secondaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
      child: SelectableText(text),
    ),
    AssistantText(:final text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SelectableText(text.trim()),
    ),
    AssistantProgress(:final text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(text.trim(), style: context.text.bodySmall),
    ),
    final ToolUse use => _ToolView(use: use),
    Notice(:final text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(text, style: TextStyle(color: context.states.bad)),
    ),
  };
}

class _ToolView extends StatefulWidget {
  const _ToolView({required this.use});

  final ToolUse use;

  @override
  State<_ToolView> createState() => _ToolViewState();
}

class _ToolViewState extends State<_ToolView> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final use = widget.use;
    final (state, color) = switch (use.state) {
      ToolState.waiting => ('waiting', context.states.off),
      ToolState.running => ('running', context.states.busy),
      ToolState.done => ('done', context.states.good),
      ToolState.failed => ('failed', context.states.bad),
      ToolState.stopped => ('stopped', context.states.off),
    };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        border: Border.all(color: context.colors.outline),
        borderRadius: BorderRadius.circular(4),
      ),
      child: InkWell(
        onTap: () => setState(() => _open = !_open),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    use.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      summarize(use.name, use.input),
                      style: monospace,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  StateLabel(state, color),
                ],
              ),
              if (use.pictures.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final picture in use.pictures) _Thumbnail(picture),
                    ],
                  ),
                ),
              if (_open) ToolDetails(use.input, use.result),
            ],
          ),
        ),
      ),
    );
  }
}

/// A picture that Claude got from a tool.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail(this.picture);

  final ToolPicture picture;

  void _enlarge(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: Stack(
        alignment: Alignment.topRight,
        children: [
          InteractiveViewer(maxScale: 6, child: Image.memory(picture.bytes)),
          Padding(
            padding: const EdgeInsets.all(6),
            child: IconButton.filled(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Enlarge the picture',
    child: InkWell(
      onTap: () => _enlarge(context),
      child: ConstrainedBox(
        // Takes its room before the picture is decoded.
        constraints: const BoxConstraints(minWidth: 48, minHeight: 120),
        child: Image.memory(
          picture.bytes,
          height: 120,
          cacheHeight: (120 * MediaQuery.devicePixelRatioOf(context)).round(),
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const Text('The picture cannot be shown.'),
        ),
      ),
    ),
  );
}
