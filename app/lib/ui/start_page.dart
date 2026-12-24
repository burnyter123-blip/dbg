import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_view.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The only way back from a connected dongle is to disconnect it.
Future<void> askToDisconnect(BuildContext context) async {
  final state = AppScope.read(context);
  final sure = await confirm(
    context,
    title: 'Disconnect?',
    text: 'The app disconnects from ${state.device!.name}.',
    action: 'Disconnect',
  );
  if (sure) await state.disconnect();
}

/// Lets the dongle type the command that starts the agent.
class StartPage extends StatefulWidget {
  const StartPage({super.key, this.isFirst = false});

  /// There is no agent yet. Otherwise this page starts another one.
  final bool isFirst;

  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  static const _systems = {'windows': 'Windows', 'linux': 'Linux'};
  static const _layouts = {'de': 'German', 'us': 'US'};

  /// The names that come with the dongle; others are shown as they are.
  static final _usualName = RegExp(
    r'^Start the agent( as administrator)?( \(.*\))?$',
  );

  String? _firing;
  String? _problem;

  Future<void> _fire(Payload payload) async {
    context.thud();
    setState(() {
      _firing = payload.id;
      _problem = null;
    });
    try {
      await AppScope.read(
        context,
      ).backend.operate('fire_payload', {'id': payload.id});
    } on BackendException catch (problem) {
      // Stays on the page: it says what to change before the next try.
      if (mounted) setState(() => _problem = problem.message);
    }
    if (mounted) setState(() => _firing = null);
  }

  static String _nameOf(Payload payload) =>
      switch (_usualName.firstMatch(payload.name)) {
        final match? => 'Start${match[1] ?? ''}',
        null => payload.name,
      };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final status = state.status;
    final isBootDrive = status?.isBootDrive ?? false;
    return PageFrame(
      page: AppPage.start,
      bar: const [Spacer()],
      header: widget.isFirst ? _buildHeader(context, state) : null,
      child: PageScroll(
        // Each of the two begins at the top.
        key: ValueKey(isBootDrive),
        maxWidth: 460,
        children: [
          isBootDrive
              ? const PageIntro(
                  title: 'Rescue mode',
                  text:
                      'The PC starts a small Linux from the dongle. Its own '
                      'disks stay untouched until you work on them.',
                )
              : const PageIntro(
                  title: 'Start the agent',
                  text:
                      'The dongle types a command on the PC. Someone has to be '
                      'signed in there, with the desktop unlocked and in '
                      'front.',
                ),
          for (final (text, isProblem) in [
            (state.problem, true),
            (state.connectionNote, false),
          ])
            if (text != null)
              Inset(top: 20, child: Note(text, isProblem: isProblem)),
          if (isBootDrive)
            const RescueView()
          else if (state.agentIsConnecting)
            Inset(
              top: 34,
              child: Row(
                children: [
                  const Busy(),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'The agent is starting. This can take a few seconds.',
                      style: context.text.bodyLarge,
                    ),
                  ),
                ],
              ),
            )
          else if (status == null)
            Inset(
              top: 34,
              child: Row(
                children: [
                  const Busy(),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Waiting for the dongle to answer.',
                      style: context.text.bodyLarge,
                    ),
                  ),
                ],
              ),
            )
          else
            ..._buildChoices(context, state, status),
          if (widget.isFirst) ..._buildOthers(context, state),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, AppState state) => HeaderRow(
    start: RoundButton(
      icon: Lucide.arrowLeft,
      tooltip: 'Disconnect',
      onPressed: () => askToDisconnect(context),
    ),
    end: RoundButton(
      icon: Lucide.settings,
      tooltip: 'Settings',
      onPressed: () => context.pages.open(AppPage.settings),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: touchTarget),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            state.device?.name ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.titleMedium,
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Dot(context.palette.good),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  'Connected',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelSmall,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  List<Widget> _buildChoices(
    BuildContext context,
    AppState state,
    DeviceStatus status,
  ) {
    var payloads = [
      for (final payload in state.payloads)
        if (payload.os == status.os) payload,
    ];
    // Most work needs these rights, so that button comes first.
    bool isAdmin(Payload payload) => payload.id.endsWith('-admin');
    payloads = [
      for (final payload in payloads)
        if (isAdmin(payload)) payload,
      for (final payload in payloads)
        if (!isAdmin(payload)) payload,
    ];
    final small = context.text.bodySmall!;
    void set(String tool, String key, String value) =>
        guarded(context, state.backend.operate(tool, {key: value}));
    return [
      const Heading('System', top: 30),
      Inset(
        child: Segments(
          options: _systems,
          selected: status.os,
          onSelected: (os) => set('set_mode', 'os', os),
        ),
      ),
      const Heading('Keyboard layout'),
      Inset(
        child: Segments(
          options: _layouts,
          selected: status.layout,
          onSelected: (layout) => set('set_layout', 'layout', layout),
        ),
      ),
      Inset(
        top: 8,
        bottom: 26,
        child: Text(
          'Must be the layout of the PC. With the wrong one the dongle types '
          'garbage and still presses Enter.',
          style: small,
        ),
      ),
      if (!status.cardPresent)
        const Inset(
          bottom: 14,
          child: Note(
            'The dongle has no SD card. The agent and the keyboard layouts '
            'are on it.',
          ),
        ),
      if (payloads.isEmpty)
        const Inset(child: Note('There is no command for this system.')),
      for (final (index, payload) in payloads.indexed)
        Inset(
          top: index == 0 ? 0 : 10,
          child: _StartButton(
            name: _nameOf(payload),
            isMain: index == 0,
            isTyping: _firing == payload.id,
            onPressed: _firing == null ? () => _fire(payload) : null,
          ),
        ),
      if (_problem case final problem?)
        Inset(top: 14, child: Note('The dongle refused: $problem')),
      Inset(
        top: 18,
        child: Text(
          status.os == 'windows'
              ? 'If Windows asks for administrator rights, the person at the '
                    'PC confirms the prompt.'
              : 'If the PC asks for administrator rights, the person there '
                    'confirms the prompt. On a Wayland desktop, the screen '
                    'can then be seen without asking there again.',
          textAlign: TextAlign.center,
          style: small,
        ),
      ),
      if (status.cardPresent) ...[
        const Heading('If the system does not start', top: 34),
        LineButton(
          icon: Lucide.lifeBuoy,
          title: 'Rescue mode',
          subtitle: 'Start the PC from the dongle',
          onTap: () => startRescueMode(context),
        ),
      ],
    ];
  }

  List<Widget> _buildOthers(BuildContext context, AppState state) => [
    if (!context.isWide) ...[
      const Heading('Without the agent', top: 34),
      LineButton(
        icon: AppPage.actions.icon,
        title: AppPage.actions.title,
        subtitle: 'Some only need the keyboard of the dongle',
        onTap: () => context.pages.open(AppPage.actions),
      ),
      LineButton(
        icon: AppPage.input.icon,
        title: AppPage.input.title,
        subtitle: 'Type and point through the dongle',
        onTap: () => context.pages.open(AppPage.input),
      ),
      LineButton(
        icon: AppPage.claude.icon,
        title: AppPage.claude.title,
        subtitle: 'Can start the agent and use the keyboard',
        onTap: () => context.pages.open(AppPage.claude),
      ),
      LineButton(
        icon: AppPage.device.icon,
        title: AppPage.device.titleIn(state),
        subtitle: 'Dongle, drive and connection',
        onTap: () => context.pages.open(AppPage.device),
      ),
      LineButton(
        icon: AppPage.activity.icon,
        title: AppPage.activity.title,
        subtitle: 'What was done so far',
        onTap: () => context.pages.open(AppPage.activity),
      ),
    ],
  ];
}

class _StartButton extends StatelessWidget {
  const _StartButton({
    required this.name,
    required this.isMain,
    required this.isTyping,
    required this.onPressed,
  });

  final String name;
  final bool isMain;
  final bool isTyping;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final content = isTyping
        ? const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Busy(),
              SizedBox(width: 10),
              Flexible(child: FitText('Typing')),
            ],
          )
        : FitText(name);
    return isMain
        ? FilledButton(onPressed: onPressed, child: content)
        : OutlinedButton(onPressed: onPressed, child: content);
  }
}
