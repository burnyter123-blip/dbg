import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../assistant/conversation.dart';
import '../assistant/voice.dart';
import '../platform/speech.dart';
import 'activity_page.dart';
import 'chat_list.dart';
import 'chat_text.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'model_picker.dart';
import 'navigation.dart';
import 'provider_setup.dart';
import 'scope.dart';
import 'theme.dart';
import 'voice_box.dart';
import 'tool_text.dart';
import 'widgets.dart';

class AssistantPage extends StatefulWidget {
  const AssistantPage({super.key, required this.message});

  final TextEditingController message;

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends State<AssistantPage> {
  late final _focus = FocusNode(onKeyEvent: _onKey);

  bool _showsChats = false;

  bool _newLine = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyUpEvent && event.logicalKey == LogicalKeyboardKey.enter) {
      _newLine = HardwareKeyboard.instance.isShiftPressed;
    }
    return KeyEventResult.ignored;
  }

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
    if (context.isPhone) _focus.unfocus();
    unawaited(state.say(text));
  }

  VoiceInput? _voice;
  SpeechInput? _speech;
  bool _canSpeak = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final speech = AppScope.read(context).platform.speech;
    if (speech == null || _voice != null) return;
    _speech = speech;
    _voice = VoiceInput(speech, onSay: _say, onEdit: _edit)
      ..addListener(_onVoice);
    unawaited(_findSpeech(speech));
  }

  Future<void> _findSpeech(SpeechInput speech) async {
    final canSpeak = await speech.isAvailable();
    if (mounted) setState(() => _canSpeak = canSpeak);
  }

  void _onVoice() {
    final problem = _voice!.problem;
    if (problem == null || !mounted) return;
    _voice!.problem = null;
    showMessage(context, problem);
  }

  void _speak() {
    context.tick();
    _focus.unfocus();
    _voice!.start(language: AppScope.read(context).settings.speechLanguage);
  }

  void _say(String text) {
    if (!mounted) return;
    final state = AppScope.read(context);
    if (state.conversation.isRunning) return _edit(text);
    context.tick();
    unawaited(state.say(text));
  }

  void _edit(String text) {
    if (!mounted) return;
    final before = widget.message.text.trim();
    widget.message.text = before.isEmpty ? text : '$before $text';
    _focus.requestFocus();
  }

  void _setLanguage(String? tag) {
    AppScope.read(context).settings.setSpeechLanguage(tag);
    _voice!.start(language: tag);
  }

  @override
  void dispose() {
    _voice?.dispose();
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
    final ready = state.settings.isAssistantReady;
    final canRenew = conversation.items.isNotEmpty;
    if (_showsChats && context.isWide) return _buildChats(context);
    return PageFrame(
      page: AppPage.assistant,
      action: Row(
        spacing: 8,
        children: [
          RoundButton(
            icon: AppPage.chats.icon,
            tooltip: AppPage.chats.title,
            onPressed: () => context.pages.open(AppPage.chats),
          ),
          RoundButton(
            icon: Lucide.squarePen,
            tooltip: 'New chat',
            onPressed: canRenew ? () => startNewChat(context) : null,
          ),
        ],
      ),
      bar: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              canRenew ? conversation.title : AppPage.assistant.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleMedium,
            ),
          ),
        ),
        IconButton(
          tooltip: AppPage.chats.title,
          icon: Icon(AppPage.chats.icon),
          onPressed: () => setState(() => _showsChats = true),
        ),
        IconButton(
          tooltip: 'New chat',
          icon: const Icon(Lucide.squarePen),
          onPressed: canRenew ? () => startNewChat(context) : null,
        ),
        _closeButton(context),
      ],
      bottom: ready ? _buildInput(context, conversation, height) : null,
      child: conversation.items.isNotEmpty
          ? Builder(builder: (context) => _buildChat(context, conversation))
          : ready
          ? _Welcome(onOpened: () => setState(() {}))
          : const _Setup(),
    );
  }

  Widget _closeButton(BuildContext context) => IconButton(
    tooltip: 'Close the assistant',
    icon: const Icon(Lucide.panelRight),
    onPressed: context.pages.closeAssistant,
  );

  Widget _buildChats(BuildContext context) {
    void close() => setState(() => _showsChats = false);
    return PageFrame(
      page: AppPage.assistant,
      bar: [
        IconButton(
          tooltip: 'Back to the chat',
          icon: const Icon(Lucide.arrowLeft),
          onPressed: close,
        ),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(AppPage.chats.title, style: context.text.titleMedium),
          ),
        ),
        IconButton(
          tooltip: 'New chat',
          icon: const Icon(Lucide.squarePen),
          onPressed: () async {
            if (await startNewChat(context) && mounted) close();
          },
        ),
        _closeButton(context),
      ],
      child: ChatList(onOpened: close),
    );
  }

  Widget _buildInput(
    BuildContext context,
    Conversation conversation,
    double height,
  ) => Padding(
    padding: EdgeInsets.symmetric(horizontal: context.isWide ? 14 : 16),
    child: ListenableBuilder(
      listenable: Listenable.merge([widget.message, _voice]),
      builder: (context, _) => _buildComposer(context, conversation, height),
    ),
  );

  Widget _buildComposer(
    BuildContext context,
    Conversation conversation,
    double height,
  ) {
    final voice = _voice;
    final modelButton = height < 420
        ? null
        : const Align(alignment: Alignment.centerLeft, child: ModelButton());
    if (voice != null && voice.isActive) {
      final isSending = voice.phase == VoicePhase.sending;
      return Composer(
        controller: widget.message,
        hint: 'Message',
        instead: VoiceText(voice),
        action: isSending ? 'Send now' : 'Done',
        icon: isSending ? Lucide.arrowUp : Lucide.check,
        footer: VoiceFooter(
          voice: voice,
          speech: _speech!,
          settings: AppScope.read(context).settings,
          onLanguage: _setLanguage,
        ),
        onSubmit: voice.sayNow,
      );
    }
    final offersVoice =
        _canSpeak && !conversation.isRunning && widget.message.text.isEmpty;
    return Composer(
      controller: widget.message,
      focusNode: _focus,
      hint: 'Message',
      inputFormatters: [if (!context.isPhone) _enterSends],
      maxLines: (height ~/ 90).clamp(1, 6),
      isMultiline: true,
      action: conversation.isRunning
          ? 'Stop the assistant'
          : offersVoice
          ? 'Speak'
          : 'Send',
      icon: conversation.isRunning
          ? Lucide.square
          : offersVoice
          ? Lucide.mic
          : Lucide.arrowUp,
      footer: modelButton,
      onSubmit: _send,
      onAction: conversation.isRunning
          ? () {
              context.thud();
              conversation.stop();
            }
          : offersVoice
          ? _speak
          : null,
    );
  }

  Widget _buildChat(BuildContext context, Conversation conversation) {
    final items = conversation.items;
    final showsWork =
        conversation.isRunning &&
        switch (items.last) {
          ToolUse(state: ToolState.running) => false,
          _ => true,
        };
    final canRetry = conversation.canRetry && _canSend(context);
    final extra = showsWork || canRetry ? 1 : 0;
    final side = context.isWide ? 18.0 : 20.0;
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
          if (index < extra) {
            return canRetry ? const _Retry() : const _Working();
          }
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

  static bool _canSend(BuildContext context) =>
      AppScope.of(context).settings.isAssistantReady;

  static double _gap(ChatItem before, ChatItem item) =>
      switch ((before, item)) {
        (ToolUse(), ToolUse()) => 0,
        (ToolUse(), _) => 8,
        (_, ToolUse()) => 10,
        _ => 16,
      };
}

class _Retry extends StatelessWidget {
  const _Retry();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Pill(
        icon: Lucide.refreshCw,
        label: 'Try again',
        onPressed: () => unawaited(AppScope.read(context).retry()),
      ),
    ),
  );
}

class _Setup extends StatelessWidget {
  const _Setup();

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final needsModel = settings.isConnected(settings.provider);
    return Missing(
      title: needsModel ? 'Choose a model' : 'Set up the assistant',
      text: needsModel
          ? '${settings.provider.title} is connected. Choose which of its '
                'models should answer.'
          : 'Connect Claude, ChatGPT or another provider, or your own server. '
                'What the assistant does on the PC, and the output it reads '
                'there, is sent to that provider.',
      actions: [
        FilledButton(
          onPressed: () =>
              needsModel ? chooseModel(context) : addProvider(context),
          child: FitText(needsModel ? 'Choose a model' : 'Add a provider'),
        ),
      ],
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onOpened});

  final VoidCallback onOpened;

  static const _mostRecent = 3;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final provider = state.settings.provider;
    return ListenableBuilder(
      listenable: state.chats,
      builder: (context, _) {
        final recent = state.chats.chats.take(_mostRecent).toList();
        return Missing(
          title: 'What should the assistant do?',
          text: [
            state.agent == null
                ? 'No agent is connected yet. The assistant can still start '
                      'it and use the keyboard and mouse.'
                : 'Describe the problem on ${state.agent!.name}. You see '
                      'every command as it runs and can stop at any time.',
            provider.hasOwnAddress
                ? 'What it does and reads there is sent to your server.'
                : 'What it does and reads there is sent to ${provider.title}.',
          ].join('\n\n'),
          actions: [
            if (recent.isNotEmpty)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Recent chats', style: context.text.bodySmall),
                  const SizedBox(height: 4),
                  for (final chat in recent)
                    _RecentChat(
                      title: chat.title,
                      when: formatWhen(chat.updated),
                      onTap: () async {
                        if (await openChat(context, chat.id)) onOpened();
                      },
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _RecentChat extends StatelessWidget {
  const _RecentChat({
    required this.title,
    required this.when,
    required this.onTap,
  });

  final String title;
  final String when;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(
            minHeight: context.isTouch ? touchTarget : 34,
          ),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.palette.line)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium,
                ),
              ),
              const SizedBox(width: 12),
              Text(when, style: context.text.bodySmall),
            ],
          ),
        ),
      ),
    ),
  );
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
            'The assistant is working',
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
    AssistantText(:final text) => ChatText(text),
    AssistantProgress(:final text) => _Thoughts(text.trim()),
    final ToolUse use => _StepView(use: use),
    Notice(:final text) => Note(text),
  };
}

class _Thoughts extends StatefulWidget {
  const _Thoughts(this.text);

  final String text;

  @override
  State<_Thoughts> createState() => _ThoughtsState();
}

class _ThoughtsState extends State<_Thoughts> {
  bool _isOpen = false;

  static const _longest = 280;

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final style = context.text.bodySmall;
    if (text.length <= _longest) return Text(text, style: style);
    return Semantics(
      button: true,
      expanded: _isOpen,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _isOpen = !_isOpen),
        child: Text(
          _isOpen
              ? text
              : '…${text.substring(text.length - _longest).trimLeft()}',
          style: style,
        ),
      ),
    );
  }
}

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
    'list_images' => Lucide.disc,
    'set_layout' || 'set_msc_image' => Lucide.plug,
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
