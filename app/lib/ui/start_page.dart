import 'package:flutter/material.dart';

import '../app_state.dart';
import '../catalog.dart';
import '../core/backend.dart';
import 'console_page.dart';
import 'frame.dart';
import 'icons.dart';
import 'media_page.dart';
import 'navigation.dart';
import 'rescue_view.dart';
import 'scope.dart';
import 'systems_page.dart';
import 'theme.dart';
import 'widgets.dart';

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

class StartPage extends StatefulWidget {
  const StartPage({super.key, this.isFirst = false});

  final bool isFirst;

  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  bool? _firing;
  String? _problem;

  Future<void> _fire(PcChoice choice, bool asAdmin) async {
    context.thud();
    setState(() {
      _firing = asAdmin;
      _problem = null;
    });
    try {
      await AppScope.read(context).backend.operate('fire_payload', {
        'system': choice.system.id,
        'desktop': ?choice.desktop?.id,
        'admin': asAdmin,
      });
    } on BackendException catch (problem) {
      if (mounted) setState(() => _problem = problem.message);
    }
    if (mounted) setState(() => _firing = null);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final status = state.status;
    final isBootDrive = status?.isRescueDrive ?? false;
    final imageIn = status != null && status.hasImageIn ? status : null;
    return PageFrame(
      page: AppPage.start,
      bar: const [Spacer()],
      header: widget.isFirst ? _buildHeader(context, state) : null,
      child: PageScroll(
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
              : state.choice?.system.needsSignIn ?? false
              ? const PageIntro(
                  title: 'Start the agent',
                  text:
                      'The dongle signs in on a text console of the PC and '
                      'types a command there.',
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
          if (imageIn != null)
            Inset(
              top: 20,
              child: Note(
                '${imageIn.image} is in the dongle as a '
                '${mediumName(isDisc: imageIn.imageIsDisc)}. No agent can '
                'start until you take it out.',
                isProblem: false,
                action: Pill(
                  label: 'Open',
                  onPressed: () => context.pages.open(AppPage.media),
                ),
              ),
            ),
          if (isBootDrive)
            const RescueView()
          else if (imageIn != null)
            ...const <Widget>[]
          else if (state.agentIsConnecting)
            const _Waiting(
              'The agent is starting. This can take a few seconds.',
            )
          else if (status == null)
            const _Waiting('Waiting for the dongle to answer.')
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
    final choice = state.choice;
    return [
      const Heading('System of the PC', top: 30),
      if (choice != null) ...[
        LineButton(
          leading: SystemLogo(choice.system),
          title: choice.system.name,
          subtitle: choice.detail,
          onTap: () => context.pages.open(AppPage.systems),
        ),
        if (choice.system.note ?? choice.desktop?.note case final note?)
          Inset(top: 4, child: Text(note, style: context.text.bodySmall)),
      ] else
        Inset(
          top: 4,
          child: FilledButton(
            onPressed: () => context.pages.open(AppPage.systems),
            child: const FitText('Choose the system'),
          ),
        ),
      if (choice != null) ..._buildStart(context, state, status, choice),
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

  List<Widget> _buildStart(
    BuildContext context,
    AppState state,
    DeviceStatus status,
    PcChoice choice,
  ) {
    final small = context.text.bodySmall!;
    const noCard = Inset(
      bottom: 14,
      child: Note(
        'The dongle has no SD card. The agent and the keyboard layouts are '
        'on it.',
      ),
    );
    if (choice.system.needsSignIn) {
      return [
        const SizedBox(height: 26),
        if (!status.cardPresent) noCard,
        Inset(
          bottom: 14,
          child: FilledButton(
            onPressed: () => context.pages.open(AppPage.console),
            child: const FitText('Sign in on a console'),
          ),
        ),
        const DesktopKeys(),
      ];
    }
    return [
      const Heading('Keyboard layout'),
      Inset(
        child: Segments(
          options: keyboardLayouts,
          selected: status.layout,
          onSelected: (layout) => guarded(
            context,
            state.backend.operate('set_layout', {'layout': layout}),
          ),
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
      if (!status.cardPresent) noCard,
      for (final asAdmin in [true, false])
        Inset(
          top: asAdmin ? 0 : 10,
          child: _StartButton(
            name: asAdmin ? 'Start as administrator' : 'Start',
            isMain: asAdmin,
            isTyping: _firing == asAdmin,
            onPressed: _firing == null ? () => _fire(choice, asAdmin) : null,
          ),
        ),
      if (_problem case final problem?)
        Inset(top: 14, child: Note('The dongle refused: $problem')),
      Inset(
        top: 18,
        child: Text(
          choice.system.isWindows
              ? 'If Windows asks for administrator rights, the person at the '
                    'PC confirms the prompt.'
              : 'If the PC asks for administrator rights, the person there '
                    'confirms the prompt. On a Wayland desktop, the screen '
                    'can then be seen without asking there again.',
          textAlign: TextAlign.center,
          style: small,
        ),
      ),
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
      if (state.status?.network case final network?)
        LineButton(
          icon: AppPage.network.icon,
          title: AppPage.network.title,
          subtitle: network.isEnabled
              ? network.summary
              : 'Share a Wi-Fi with the PC through the dongle',
          onTap: () => context.pages.open(AppPage.network),
        ),
      LineButton(
        icon: AppPage.media.icon,
        title: AppPage.media.title,
        subtitle: 'An ISO from the SD card, as a DVD drive or a USB stick',
        onTap: () => context.pages.open(AppPage.media),
      ),
      LineButton(
        icon: AppPage.assistant.icon,
        title: AppPage.assistant.title,
        subtitle: 'Can start the agent and use the keyboard',
        onTap: () => context.pages.open(AppPage.assistant),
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

class _Waiting extends StatelessWidget {
  const _Waiting(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Inset(
    top: 34,
    child: Row(
      children: [
        const Busy(),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: context.text.bodyLarge)),
      ],
    ),
  );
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
