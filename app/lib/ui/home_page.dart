import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import 'actions_page.dart';
import 'activity_page.dart';
import 'connection_state.dart';
import 'format.dart';
import 'frame.dart';
import 'navigation.dart';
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
    if (text.isEmpty) return context.pages.openClaude();
    _question.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    context.tick();
    if (!state.settings.claudeReady || state.conversation.isRunning) {
      return context.pages.openClaude(text: text);
    }
    unawaited(state.say(text));
    context.pages.openClaude();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final agent = state.agent;
    // While the page fades out.
    if (agent == null) return const SizedBox.shrink();
    void open(AppPage page) => context.pages.open(page);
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
              child: Composer(
                controller: _question,
                hint: 'Ask Claude about this PC',
                action: 'Ask Claude',
                onSubmit: _ask,
              ),
            ),
      child: PageScroll(
        maxWidth: 520,
        children: [
          PageIntro(title: agent.name),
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
            (state.connectionNote, false),
          ])
            if (text != null)
              Inset(top: 18, child: Note(text, isProblem: isProblem)),
          Inset(top: 22, bottom: 12, child: _SessionCode(agent.sessionCode)),
          if (!context.isWide) ...[
            LineButton(
              icon: AppPage.actions.icon,
              title: AppPage.actions.title,
              subtitle: runningAction(state) ?? 'Install, remove and repair',
              onTap: () => open(AppPage.actions),
            ),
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
          ] else ...[
            Fact('System', '${agent.osVersion}, ${agent.arch}'),
            Fact('User', agent.user),
            Fact('Shells', agent.shells.map(shellName).join(', ')),
          ],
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

/// Read aloud and compared with the window on the PC.
class _SessionCode extends StatelessWidget {
  const _SessionCode(this.code);

  final String code;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      'Session code, must match the window on the PC',
      style: context.text.bodySmall!.copyWith(height: 1.35),
    );
    final value = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: context.hasLargeText
          ? Alignment.centerLeft
          : Alignment.centerRight,
      child: SelectableText(
        code,
        maxLines: 1,
        style: monospace.copyWith(
          fontSize: 19,
          height: 1.4,
          letterSpacing: 0.38,
          fontWeight: FontWeight.w500,
          color: context.palette.ink,
        ),
      ),
    );
    final line = BorderSide(color: context.palette.line);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(top: line, bottom: line),
      ),
      child: context.hasLargeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, const SizedBox(height: 6), value],
            )
          : Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: 12),
                Expanded(child: value),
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
