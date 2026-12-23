import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../assistant/conversation.dart';
import 'activity_page.dart';
import 'common.dart';
import 'edges.dart';
import 'theme.dart';
import 'tool_text.dart';

/// Chat with Claude, which works on the client through the same tools.
const _chatWidth = 760.0;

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
          return PageFrame(
            child: Missing(
              'The assistant needs a Claude API key. What it does on the '
              'client, and the output it reads there, is sent to the Claude '
              'API.',
              icon: Icons.key_outlined,
              action: FilledButton(
                onPressed: openSettings,
                child: const Text('Enter the API key'),
              ),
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
            const SizedBox(
              width: 340,
              child: PageFrame(child: ActivityList(title: 'Activity')),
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
    context.tick();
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
      builder: (context, size) => _build(
        context,
        state,
        conversation,
        items,
        size.maxHeight - MediaQuery.paddingOf(context).vertical,
      ),
    );
  }

  Widget _build(
    BuildContext context,
    AppState state,
    Conversation conversation,
    List<ChatItem> items,
    double height,
  ) => PageFrame(
    // Not above an on-screen keyboard in landscape.
    top: height > 200 ? _buildTop(context, state, conversation) : null,
    bottom: Composer(
      maxWidth: _chatWidth,
      field: TextField(
        controller: _input,
        focusNode: _focus,
        // On-screen keyboards have no Shift+Enter; Send is close.
        inputFormatters: [if (!context.isPhone) _enterSends],
        minLines: 1,
        maxLines: (height ~/ 50).clamp(1, 6),
        decoration: Composer.decoration('What should be done on the client?'),
      ),
      button: conversation.isRunning
          ? FilledButton(
              onPressed: () {
                context.thud();
                conversation.stop();
              },
              style: FilledButton.styleFrom(
                backgroundColor: context.states.bad,
                foregroundColor: context.colors.onError,
              ),
              child: const Text('Stop'),
            )
          : FilledButton(onPressed: _send, child: const Text('Send')),
    ),
    child: Builder(
      builder: (context) => items.isEmpty
          ? Missing(
              state.agent == null
                  ? 'No agent is connected yet. The assistant can still '
                        'start it and use the keyboard and mouse.'
                  : 'Describe the problem on ${state.agent!.name}. You see '
                        'every command as it runs and can stop at any '
                        'time.',
              icon: Icons.forum_outlined,
            )
          : ListView.builder(
              physics: onlyWhenLonger,
              reverse: true,
              padding: context.edges(),
              itemCount: items.length,
              itemBuilder: (context, index) => Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _chatWidth),
                  child: SizedBox(
                    width: double.infinity,
                    child: _ItemView(item: items[items.length - 1 - index]),
                  ),
                ),
              ),
            ),
    ),
  );

  Widget _buildTop(
    BuildContext context,
    AppState state,
    Conversation conversation,
  ) {
    final model = state.settings.model.name;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l + Space.xs, 0, Space.s, 0),
      child: Row(
        children: [
          Expanded(
            child: conversation.isRunning
                ? DefaultTextStyle.merge(
                    style: context.text.bodySmall,
                    child: StateLabel(
                      '$model is working',
                      context.states.busy,
                      isBusy: true,
                    ),
                  )
                : Text(
                    model,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall,
                  ),
          ),
          TextButton(
            onPressed: conversation.items.isEmpty
                ? null
                : state.newConversation,
            child: const Text('New chat'),
          ),
        ],
      ),
    );
  }
}

class _ItemView extends StatelessWidget {
  const _ItemView({required this.item});

  final ChatItem item;

  @override
  Widget build(BuildContext context) => switch (item) {
    OperatorMessage(:final text) => Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(
          left: Space.xxl,
          top: Space.l,
          bottom: Space.m,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.l,
          vertical: Space.m,
        ),
        decoration: BoxDecoration(
          color: context.colors.primaryContainer,
          borderRadius: const BorderRadius.all(
            Corner.panel,
          ).copyWith(bottomRight: const Radius.circular(6)),
        ),
        child: SelectableText(
          text,
          style: context.text.bodyLarge!.copyWith(
            color: context.colors.onPrimaryContainer,
          ),
        ),
      ),
    ),
    AssistantText(:final text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: SelectableText(text.trim(), style: context.text.bodyLarge),
    ),
    AssistantProgress(:final text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Text(text.trim(), style: context.text.bodySmall),
    ),
    final ToolUse use => _ToolView(use: use),
    Notice(:final text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Note(text),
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: context.colors.surfaceContainer,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Corner.control),
          side: BorderSide(color: context.colors.outlineVariant),
        ),
        child: Semantics(
          expanded: _open,
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.m,
                vertical: 10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          use.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.labelMedium!.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.s),
                      Flexible(
                        child: DefaultTextStyle.merge(
                          style: context.text.labelMedium!.copyWith(
                            color: use.state == ToolState.failed
                                ? color
                                : context.colors.onSurfaceVariant,
                          ),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: StateLabel(
                              state,
                              color,
                              isBusy: use.state == ToolState.running,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    summarize(use.name, use.input),
                    style: monospace.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (use.pictures.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s),
                      child: Wrap(
                        spacing: Space.s,
                        runSpacing: Space.s,
                        children: [
                          for (final picture in use.pictures)
                            _Thumbnail(picture),
                        ],
                      ),
                    ),
                  Unfold(
                    isOpen: _open,
                    child: ToolDetails(use.input, use.result),
                  ),
                ],
              ),
            ),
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
    builder: (context) => Dialog.fullscreen(
      backgroundColor: context.states.picture,
      child: Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              maxScale: 6,
              child: Center(child: Image.memory(picture.bytes)),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(Space.m),
                child: IconButton(
                  style: IconButton.styleFrom(
                    backgroundColor: context.colors.surfaceContainer,
                    foregroundColor: context.colors.onSurface,
                  ),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  static const _height = 140.0;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Enlarge the picture',
    child: Material(
      color: context.colors.surfaceContainerHigh,
      borderRadius: const BorderRadius.all(Corner.key),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _enlarge(context),
        child: ConstrainedBox(
          // Takes its room before the picture is decoded.
          constraints: const BoxConstraints(minWidth: 48, minHeight: _height),
          child: Image.memory(
            picture.bytes,
            height: _height,
            cacheHeight: (_height * MediaQuery.devicePixelRatioOf(context))
                .round(),
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const Padding(
              padding: EdgeInsets.all(Space.m),
              child: Text('The picture cannot be shown.'),
            ),
          ),
        ),
      ),
    ),
  );
}
