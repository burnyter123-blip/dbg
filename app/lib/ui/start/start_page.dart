import 'package:flutter/material.dart';

import '../../app_state.dart';
import '../../catalog.dart';
import '../../core/backend.dart';
import '../control/keyboard_picker.dart';
import '../frame.dart';
import '../icons.dart';
import '../navigation.dart';
import '../pc/console_page.dart';
import '../rescue/rescue_view.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'home_page.dart';
import 'systems_page.dart';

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
                      'The PC starts from the dongle. Its disks stay untouched '
                      'until you work on them.',
                )
              : state.choice?.system.needsSignIn ?? false
              ? const PageIntro(title: 'Start the agent')
              : const PageIntro(
                  title: 'Start the agent',
                  text:
                      'The desktop of the PC has to be unlocked and in front.',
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
                '${imageIn.image} is in the dongle. Take it out to start the agent.',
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
            const Waiting('The agent is starting.', top: 34)
          else if (status == null)
            const Waiting('Waiting for the dongle to answer.', top: 34)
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
          OneLine(state.device?.name ?? '', style: context.text.titleMedium),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Dot(context.palette.good),
              const SizedBox(width: 7),
              Flexible(
                child: OneLine('Connected', style: context.text.labelSmall),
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
          Remark(note, top: 4),
      ] else
        Inset(
          top: 4,
          child: MainButton(
            'Choose the system',
            () => context.pages.open(AppPage.systems),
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
    const noCard = Inset(
      bottom: 14,
      child: Note('The dongle has no SD card, so there is no agent to start.'),
    );
    if (choice.system.needsSignIn) {
      return [
        const SizedBox(height: 26),
        if (!status.cardPresent) noCard,
        Inset(
          bottom: 14,
          child: MainButton(
            'Sign in on a console',
            () => context.pages.open(AppPage.console),
          ),
        ),
        const DesktopKeys(),
      ];
    }
    return [
      const Heading('Keyboard layout'),
      const KeyboardLine(),
      Remark(
        'Must match the layout that is set on the PC.',
        top: 4,
        bottom: 26,
      ),
      if (!status.cardPresent) noCard,
      for (final asAdmin in [true, false])
        Inset(
          top: asAdmin ? 0 : 10,
          child: (asAdmin ? MainButton.new : SideButton.new)(
            asAdmin ? 'Start as administrator' : 'Start',
            _firing == null ? () => _fire(choice, asAdmin) : null,
            isTyping: _firing == asAdmin,
          ),
        ),
      if (_problem case final problem?)
        Inset(top: 14, child: Note('The dongle refused: $problem')),
      Remark(
        'If the PC asks for administrator rights, someone there has to '
        'confirm.',
        top: 18,
        isCentered: true,
      ),
    ];
  }

  List<Widget> _buildOthers(BuildContext context, AppState state) => [
    if (!context.isWide) ...[
      const Heading('Tools', top: 34),
      ...toolLines(context, state),
      for (final (page, subtitle) in const [
        (AppPage.assistant, 'Can start the agent and use the keyboard'),
        (AppPage.device, 'Dongle, drive and connection'),
        (AppPage.activity, 'What was done so far'),
      ])
        LineButton(
          icon: page.icon,
          title: page.titleIn(state),
          subtitle: subtitle,
          onTap: () => context.pages.open(page),
        ),
    ],
  ];
}
