import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../assistant/conversation.dart';
import 'activity_page.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'tool_text.dart';
import 'widgets.dart';

/// The chat with Claude, which works on the PC through the same tools. A page on
/// phones, a panel next to the page on computers.
class ClaudePage extends StatefulWidget {
  const ClaudePage({super.key, required this.message});

  final TextEditingController message;

  @override
  State<ClaudePage> createState() => _ClaudePageState();
}

class _ClaudePageState extends State<ClaudePage> {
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
    final state = AppScope.read(context);
    final text = widget.message.text.trim();
    if (text.isEmpty || state.conversation.isRunning) return;
    context.tick();
    widget.message.clear();
    // The answer needs the room of the on-screen keyboard.
    if (context.isPhone) _focus.unfocus();
    unawaited(state.say(text));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state.conversation,
      builder: (context, _) => LayoutBuilder(
        builder: (context, size) => _build(context, state, size.maxHeight),
      ),
    );
  }

  Widget _build(BuildContext context, AppState state, double height) {
    final conversation = state.conversation;
    final ready = state.settings.claudeReady;
    final canRenew = conversation.items.isNotEmpty;
    return PageFrame(
      page: AppPage.claude,
      action: RoundButton(
        icon: Lucide.squarePen,
        tooltip: 'New chat',
        onPressed: canRenew ? state.newConversation : null,
      ),
      bar: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              AppPage.claude.title,
              maxLines: 1,
              style: context.text.titleMedium,
            ),
          ),
        ),
        IconButton(
          tooltip: 'New chat',
          icon: const Icon(Lucide.squarePen),
          onPressed: canRenew ? state.newConversation : null,
        ),
        IconButton(
          tooltip: 'Close Claude',
          icon: const Icon(Lucide.panelRight),
          onPressed: context.pages.closeClaude,
        ),
      ],
      bottom: ready ? _buildInput(context, conversation, height) : null,
      child: !ready
          ? Missing(
              title: 'Claude is not set up',
              text:
                  'Connect your Claude subscription or enter an API key in the '
                  'settings first. What Claude does on the PC, and the output '
                  'it reads there, is sent to the Claude API.',
              actions: [
                FilledButton(
                  onPressed: () => context.pages.open(AppPage.settings),
                  child: const FitText('Open settings'),
                ),
              ],
            )
          : conversation.items.isEmpty
          ? Missing(
              title: 'What should Claude do?',
              text: [
                state.agent == null
                    ? 'No agent is connected yet. Claude can still start it '
                          'and use the keyboard and mouse.'
                    : 'Describe the problem on ${state.agent!.name}. You see '
                          'every command as it runs and can stop at any time.',
                'What it does and reads there is sent to the Claude API. '
                    'Model: ${state.settings.model.name}.',
              ].join('\n\n'),
            )
          : Builder(builder: (context) => _buildChat(context, conversation)),
    );
  }

  Widget _buildInput(
    BuildContext context,
    Conversation conversation,
    double height,
  ) => Padding(
    padding: EdgeInsets.symmetric(horizontal: context.isWide ? 14 : 16),
    child: Composer(
      controller: widget.message,
      focusNode: _focus,
      hint: 'Message',
      // On-screen keyboards have no Shift+Enter; the button is close.
      inputFormatters: [if (!context.isPhone) _enterSends],
      maxLines: (height ~/ 90).clamp(1, 6),
      isMultiline: true,
      action: conversation.isRunning ? 'Stop Claude' : 'Send',
      icon: conversation.isRunning ? Lucide.square : Lucide.arrowUp,
      onSubmit: _send,
      onAction: conversation.isRunning
          ? () {
              context.thud();
              conversation.stop();
            }
          : null,
    ),
  );

  Widget _buildChat(BuildContext context, Conversation conversation) {
    final items = conversation.items;
    final showsWork =
        conversation.isRunning &&
        switch (items.last) {
          ToolUse(state: ToolState.running) => false,
          _ => true,
        };
    final extra = showsWork ? 1 : 0;
    final side = context.isWide ? 18.0 : 20.0;
    // Reversed: it stays at its end while the answer grows. A short chat still
    // starts at the top.
    return Align(
      alignment: Alignment.topCenter,
      child: ListView.builder(
        physics: onlyWhenLonger,
        reverse: true,
        shrinkWrap: true,
        padding:
            context.edges(vertical: context.isWide ? 18 : 14) +
            EdgeInsets.symmetric(horizontal: side),
        itemCount: items.length + extra,
        itemBuilder: (context, index) {
          if (index < extra) return const _Working();
          final position = items.length - 1 - (index - extra);
          final item = items[position];
          return Padding(
            padding: EdgeInsets.only(
              top: position == 0 ? 0 : _gap(items[position - 1], item),
            ),
            child: _ItemView(item: item),
          );
        },
      ),
    );
  }

  /// Steps belong together, everything else stands apart.
  static double _gap(ChatItem before, ChatItem item) =>
      switch ((before, item)) {
        (ToolUse(), ToolUse()) => 0,
        (ToolUse(), _) => 8,
        (_, ToolUse()) => 10,
        _ => 16,
      };
}

class _Working extends StatelessWidget {
  const _Working();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: Row(
      children: [
        Busy(size: context.isTouch ? 17 : 16),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Claude is working',
            style: context.text.bodyMedium!.copyWith(
              color: context.palette.mute,
            ),
          ),
        ),
      ],
    ),
  );
}

class _ItemView extends StatelessWidget {
  const _ItemView({required this.item});

  final ChatItem item;

  @override
  Widget build(BuildContext context) => switch (item) {
    OperatorMessage(:final text) => Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(maxWidth: context.isTouch ? 300 : 290),
        padding: context.isTouch
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 11)
            : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: context.palette.fill,
          borderRadius: BorderRadius.circular(20),
          border: context.palette.outline,
        ),
        child: SelectableText(text, style: context.text.bodyLarge),
      ),
    ),
    AssistantText(:final text) => SelectableText(
      text.trim(),
      style: context.text.bodyLarge!.copyWith(height: 1.45),
    ),
    AssistantProgress(:final text) => Text(
      text.trim(),
      style: context.text.bodySmall,
    ),
    final ToolUse use => _StepView(use: use),
    Notice(:final text) => Note(text),
  };
}

/// One line for what Claude did, with the rest behind it.
class _StepView extends StatefulWidget {
  const _StepView({required this.use});

  final ToolUse use;

  @override
  State<_StepView> createState() => _StepViewState();
}

class _StepViewState extends State<_StepView> {
  bool _isOpen = false;

  static IconData _iconOf(String tool) => switch (tool) {
    'screenshot' => Lucide.camera,
    'pointer' => Lucide.mousePointer2,
    'inject_hid' => Lucide.keyboard,
    'upload' => Lucide.upload,
    'download' => Lucide.download,
    'fire_payload' || 'get_status' || 'list_payloads' => Lucide.plug,
    'set_mode' || 'set_layout' || 'set_msc_image' => Lucide.plug,
    _ when tool.startsWith('file_') => Lucide.file,
    _ => Lucide.squareTerminal,
  };

  @override
  Widget build(BuildContext context) {
    final use = widget.use;
    final palette = context.palette;
    final isTouch = context.isTouch;
    final isFailed = use.state == ToolState.failed;
    final color = isFailed ? palette.bad : palette.mute;
    final isBusy =
        use.state == ToolState.running || use.state == ToolState.waiting;
    final step = describeStep(use.name, use.input, isRunning: isBusy);
    final ending = switch (use.state) {
      ToolState.waiting => ', waiting',
      ToolState.failed => ', failed',
      ToolState.stopped => ', stopped',
      ToolState.running || ToolState.done => '',
    };
    final size = isTouch ? 17.0 : 16.0;
    final inset = size + 10;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _isOpen,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _isOpen = !_isOpen),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: isTouch ? touchTarget : 32,
                ),
                child: Row(
                  children: [
                    switch (use.state) {
                      ToolState.running => Busy(size: size),
                      ToolState.failed => Icon(
                        Lucide.circleX,
                        size: size,
                        color: color,
                      ),
                      ToolState.stopped => Icon(
                        Lucide.circleStop,
                        size: size,
                        color: color,
                      ),
                      _ => Icon(_iconOf(use.name), size: size, color: color),
                    },
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: step.object.isEmpty
                                  ? step.words
                                  : '${step.words} ',
                            ),
                            if (step.object.isNotEmpty)
                              TextSpan(
                                text: step.object,
                                style: monospace.copyWith(
                                  fontSize: isTouch ? 13.5 : 13,
                                  height: null,
                                ),
                              ),
                            TextSpan(text: ending),
                          ],
                        ),
                        maxLines: context.hasLargeText ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodyMedium!.copyWith(
                          fontSize: isTouch ? 15 : 13.5,
                          color: color,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      _isOpen ? Lucide.chevronDown : Lucide.chevronRight,
                      size: isTouch ? 15 : 14,
                      color: palette.mute,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (use.pictures.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 6, 0, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final picture in use.pictures) _Thumbnail(picture),
              ],
            ),
          ),
        Unfold(
          isOpen: _isOpen,
          child: Padding(
            padding: EdgeInsets.fromLTRB(inset, 2, 0, 10),
            child: ToolDetails(use.name, use.input, use.result),
          ),
        ),
      ],
    );
  }
}

/// A picture that Claude got from a tool.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail(this.picture);

  final ToolPicture picture;

  static const _width = 190.0;

  void _enlarge(BuildContext context) => showDialog<void>(
    context: context,
    useSafeArea: false,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: Palette.picture,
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
                padding: const EdgeInsets.all(16),
                child: RoundButton(
                  icon: Lucide.x,
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final width = min(_width, size.maxWidth);
      return Tooltip(
        message: 'Enlarge the picture',
        child: Material(
          color: context.palette.fill,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _enlarge(context),
            child: ConstrainedBox(
              // Takes its room before the picture is decoded.
              constraints: BoxConstraints(minWidth: width, minHeight: 60),
              child: Image.memory(
                picture.bytes,
                width: width,
                cacheWidth: (width * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('The picture cannot be shown.'),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
