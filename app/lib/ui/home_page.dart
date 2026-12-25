import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import 'actions_page.dart';
import 'activity_page.dart';
import 'connection_state.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_displays.dart';
import 'rescue_overview.dart';
import 'rescue_parts.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The connected PC and what can be done with it.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _question = TextEditingController();

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  /// Opens the chat with the question. It waits there if it cannot be sent yet.
  void _ask() {
    final state = AppScope.read(context);
    final text = _question.text.trim();
    if (text.isEmpty) return context.pages.openAssistant();
    _question.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    context.tick();
    if (!state.settings.isAssistantReady || state.conversation.isRunning) {
      return context.pages.openAssistant(text: text);
    }
    unawaited(state.say(text));
    context.pages.openAssistant();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final agent = state.agent;
    // While the page fades out.
    if (agent == null) return const SizedBox.shrink();
    void open(AppPage page) => context.pages.open(page);
    final isRescue = state.rescue.isReady;
    return PageFrame(
      page: AppPage.first,
      bar: const [Spacer()],
      header: HeaderRow(
        start: const SizedBox.shrink(),
        end: Row(
          spacing: 10,
          children: [
            RoundButton(
              icon: AppPage.activity.icon,
              tooltip: 'Activity',
              onPressed: () => open(AppPage.activity),
            ),
            RoundButton(
              icon: AppPage.settings.icon,
              tooltip: 'Settings',
              onPressed: () => open(AppPage.settings),
            ),
          ],
        ),
      ),
      bottom: context.isWide
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ListenableBuilder(
                listenable: Listenable.merge([state.conversation, state.chats]),
                builder: (context, _) {
                  final chat = state.conversation;
                  final hasChat = chat.items.isNotEmpty;
                  return Composer(
                    controller: _question,
                    hint: hasChat
                        ? 'Go on with this chat'
                        : 'Ask about this PC',
                    action: 'Ask the assistant',
                    onSubmit: _ask,
                    header: hasChat
                        ? _ChatLink(
                            title: chat.title,
                            label: 'Back to the chat',
                            isRunning: chat.isRunning,
                            onTap: context.pages.openAssistant,
                          )
                        : state.chats.chats.isNotEmpty
                        ? _ChatLink(
                            title: 'Earlier chats',
                            onTap: () => open(AppPage.chats),
                          )
                        : null,
                  );
                },
              ),
            ),
      child: PageScroll(
        maxWidth: 520,
        children: [
          if (isRescue) const RescueIntro() else PageIntro(title: agent.name),
          Inset(
            top: 8,
            child: ConnectionLine(
              name: (agent) => 'Connected as ${agent.user}',
              style: context.text.bodyMedium!.copyWith(
                color: context.palette.mute,
              ),
            ),
          ),
          for (final (text, isProblem) in [
            (state.problem, true),
            (rescueProblem(state.rescue), false),
            (state.connectionNote, false),
          ])
            if (text != null)
              Inset(top: 18, child: Note(text, isProblem: isProblem)),
          const SizedBox(height: 20),
          if (isRescue) ...[
            const RescueHealth(),
            if (!context.isWide) const RescueTools(),
            const RescueChecks(),
            if (!context.isWide) const Heading('Tools'),
          ],
          if (!context.isWide) ...[
            LineButton(
              icon: AppPage.actions.icon,
              title: AppPage.actions.title,
              subtitle: runningAction(state) ?? 'Install, remove and repair',
              onTap: () => open(AppPage.actions),
            ),
            if (!isRescue)
              LineButton(
                icon: AppPage.screen.icon,
                title: AppPage.screen.title,
                subtitle: 'Watch and click',
                onTap: () => open(AppPage.screen),
              ),
            LineButton(
              icon: AppPage.terminal.icon,
              title: AppPage.terminal.title,
              subtitle: agent.shells.isEmpty
                  ? 'No shell found'
                  : shellName(agent.shells.first),
              onTap: () => open(AppPage.terminal),
            ),
            LineButton(
              icon: AppPage.files.icon,
              title: AppPage.files.title,
              subtitle: 'View, upload and download',
              onTap: () => open(AppPage.files),
            ),
            LineButton(
              icon: AppPage.input.icon,
              title: AppPage.input.title,
              subtitle: 'Works without the agent too',
              onTap: () => open(AppPage.input),
            ),
          ] else if (!isRescue) ...[
            Fact('System', '${agent.osVersion}, ${agent.arch}'),
            Fact('User', agent.user),
            Fact('Shells', agent.shells.map(shellName).join(', ')),
          ],
          if (isRescue) const RescueEnd(),
          if (state.activity.isNotEmpty) ...[
            const Heading('Recent'),
            for (final entry in state.activity.take(3))
              _Recent(key: ValueKey(entry.id), entry: entry),
          ],
          if (!context.isWide) ...[
            const Heading('Connection'),
            LineButton(
              icon: AppPage.device.icon,
              title: AppPage.device.titleIn(state),
              subtitle: 'Dongle, details and disconnect',
              onTap: () => open(AppPage.device),
            ),
          ],
        ],
      ),
    );
  }
}

class _Recent extends StatefulWidget {
  const _Recent({super.key, required this.entry});

  final ActivityEntry entry;

  @override
  State<_Recent> createState() => _RecentState();
}

class _RecentState extends State<_Recent> {
  /// The time that has passed is part of the text.
  late final _clock = Timer.periodic(
    const Duration(seconds: 30),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _clock;
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final ago = formatAgo(DateTime.now().difference(entry.started));
    return LineButton(
      leading: ActivityMark(entry.state),
      title: titleOf(entry),
      subtitle: [
        sourceOf(entry),
        switch (entry.state) {
          ActivityState.running => 'running',
          ActivityState.done => ago,
          ActivityState.failed => 'failed $ago',
          ActivityState.stopped => 'stopped $ago',
        },
      ].join(', '),
      onTap: () => showSheet<void>(
        context,
        title: titleOf(entry),
        subtitle: '${sourceOf(entry)}, ${formatTime(entry.started)}',
        builder: (context) => Inset(
          top: 8,
          child: ToolDetails(entry.tool, entry.arguments, entry.result),
        ),
      ),
    );
  }
}

/// Leads from the message line to the chat that it belongs to.
class _ChatLink extends StatelessWidget {
  const _ChatLink({
    required this.title,
    this.label,
    this.isRunning = false,
    required this.onTap,
  });

  final String title;

  /// What a screen reader says before the title.
  final String? label;
  final bool isRunning;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      label: label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: touchTarget),
            padding: const EdgeInsets.only(right: 16),
            child: Row(
              children: [
                if (isRunning)
                  const Busy()
                else
                  Icon(Lucide.messageCircle, size: 18, color: palette.mute),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium!.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Icon(Lucide.chevronRight, size: 18, color: palette.faint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
