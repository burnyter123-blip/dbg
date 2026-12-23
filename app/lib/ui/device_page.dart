import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/backend.dart';
import '../link/device_link.dart';
import 'common.dart';
import 'connection.dart';
import 'edges.dart';
import 'theme.dart';

/// The way to the client and everything about both of its ends.
class DevicePage extends StatefulWidget {
  const DevicePage({super.key});

  @override
  State<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<DevicePage> {
  StreamSubscription<List<FoundDevice>>? _scan;
  List<FoundDevice> _found = const [];
  Object? _scanProblem;
  late final AppLifecycleListener _lifecycle;

  /// Keeps its state when a rotated phone gets another layout.
  final _payloads = GlobalKey();

  final _scroll = ScrollController();
  String? _session;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _stopScan);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = AppScope.of(context).agent?.sessionCode;
    if (session != null && session != _session) _showSessionCode();
    _session = session;
  }

  /// It is on the card at the top, and the operator was at the payloads.
  void _showSessionCode() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    final duration = context.motion(Motion.medium);
    if (duration == Duration.zero) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: duration, curve: Motion.curve);
    }
  });

  @override
  void dispose() {
    _scroll.dispose();
    _lifecycle.dispose();
    _scan?.cancel();
    super.dispose();
  }

  void _stopScan() {
    if (_scan == null) return;
    _scan?.cancel();
    setState(() => _scan = null);
  }

  void _toggleScan() {
    if (_scan != null) return _stopScan();
    setState(() {
      _scanProblem = null;
      _scan = AppScope.read(context).bluetooth.scan().listen(
        (found) => setState(() => _found = found),
        onError: (Object error) => setState(() {
          _scanProblem = error;
          _scan = null;
        }),
      );
    });
  }

  Future<void> _connect(DeviceTransport transport, FoundDevice device) async {
    _scan?.cancel();
    setState(() {
      _scan = null;
      _scanProblem = null;
      _found = const [];
    });
    final state = AppScope.read(context);
    await state.connect(transport, device, _askPasskey);
    if (mounted && state.phase == LinkPhase.connected) context.thud();
  }

  Future<int?> _askPasskey() async {
    final text = await askText(
      context,
      title: 'Pair with the device',
      note: 'Enter the six digits on the display of the device.',
      action: 'Pair',
      keyboard: TextInputType.number,
      isCode: true,
    );
    return text == null ? null : int.tryParse(text.replaceAll(' ', ''));
  }

  Future<void> _forget(FoundDevice device) async {
    try {
      await AppScope.read(context).bluetooth.forget(device);
    } on LinkException catch (problem) {
      if (mounted) showMessage(context, problem.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final isConnected = state.phase == LinkPhase.connected;
    const gap = SizedBox(height: Space.xl);
    final notes = [
      if (state.problem case final problem?) Note(problem),
      if (state.connectionNote case final note?) Note(note, tone: Tone.note),
    ];
    final card = _buildCard(context, state);
    final main = [
      ...[
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: note,
          ),
      ],
      if (isConnected)
        _PayloadSection(key: _payloads)
      else if (state.phase == LinkPhase.disconnected)
        ..._buildSearch(context, state),
    ];
    const facts = [_AgentSection(), _StatusSection()];
    return PageFrame(
      child: SingleChildScrollView(
        controller: _scroll,
        padding: context.edges(vertical: Space.s),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: context.isWide && isConnected ? 1040 : 600,
            ),
            child: context.isWide && isConnected
                ? Padding(
                    padding: const EdgeInsets.only(top: Space.s),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 6,
                          child: Column(children: [card, gap, ...main]),
                        ),
                        const SizedBox(width: Space.xl),
                        const Expanded(flex: 5, child: Column(children: facts)),
                      ],
                    ),
                  )
                : Column(
                    children: [card, gap, ...main, if (isConnected) ...facts],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildCard(BuildContext context, AppState state) {
    final isScanning = _scan != null;
    Widget space(Widget child, [double top = Space.xs]) => Padding(
      padding: EdgeInsets.only(top: top),
      child: child,
    );
    // The thumb gets the whole width, a mouse does not need it.
    Widget action(Widget button) => space(
      context.isWide
          ? Align(alignment: Alignment.centerLeft, child: button)
          : button,
      Space.l,
    );
    final (title, children) = switch (state.phase) {
      LinkPhase.disconnected => (
        isScanning ? 'Looking for devices' : 'Not connected',
        [
          space(
            Text(
              isScanning
                  ? 'Scanning. The device shows its name on its display.'
                  : 'Plug the device into the client and scan for it. Its name '
                        'is on its display.',
            ),
          ),
          action(
            isScanning
                ? OutlinedButton(
                    style: ConnectionCard.quietButton(context),
                    onPressed: _toggleScan,
                    child: const Text('Stop scanning'),
                  )
                : FilledButton(
                    style: ConnectionCard.mainButton(context),
                    onPressed: () {
                      context.tick();
                      _toggleScan();
                    },
                    child: const Text('Scan'),
                  ),
          ),
        ],
      ),
      LinkPhase.connecting => (
        'Connecting to ${state.device!.name}',
        [
          if (context.isPhone && !state.device!.paired)
            space(
              const Text(
                'Android asks for a pairing code: enter the six digits on the '
                'display of the device. If no window opens, look in the '
                'notifications.',
              ),
            ),
        ],
      ),
      LinkPhase.connected => (
        state.agent?.name ??
            (state.agentIsConnecting
                ? 'The agent is starting'
                : 'Device connected'),
        [
          if (state.agent case final agent?)
            space(_SessionCode(agent.sessionCode))
          else
            space(
              Text(
                state.agentIsConnecting
                    ? 'This can take a few seconds.'
                    : 'Start the agent on the client to work on it.',
              ),
            ),
          action(
            OutlinedButton(
              style: ConnectionCard.quietButton(context),
              onPressed: state.disconnect,
              child: const Text('Disconnect'),
            ),
          ),
        ],
      ),
    };
    return ConnectionCard(
      isScanning: isScanning,
      title: title,
      children: children,
    );
  }

  List<Widget> _buildSearch(BuildContext context, AppState state) {
    final simulator = state.simulator;
    return [
      if (_scanProblem case final problem?)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.xl),
          child: Note(
            '$problem',
            action: problem is PermissionException
                ? OutlinedButton(
                    onPressed: state.platform.openAppSettings,
                    child: const Text('Open the app settings'),
                  )
                : null,
          ),
        )
      else if (_found.isNotEmpty)
        Section(
          title: 'Devices nearby',
          child: Panel(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(
              children: [
                for (final (index, device) in _found.indexed) ...[
                  if (index > 0)
                    const Divider(indent: Space.l, endIndent: Space.l),
                  _DeviceRow(
                    device: device,
                    onConnect: () => _connect(state.bluetooth, device),
                    onForget: device.paired ? () => _forget(device) : null,
                  ),
                ],
              ],
            ),
          ),
        ),
      if (simulator != null)
        Section(
          title: 'Development',
          child: Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The simulated device needs no hardware. Its agent is real: '
                  'commands run on this ${context.host}'
                  '${context.isPhone ? ', with the rights of this app' : ''}.',
                  style: context.text.bodySmall,
                ),
                const SizedBox(height: Space.m),
                OutlinedButton(
                  onPressed: () async => _connect(
                    simulator,
                    (await simulator.scan().first).single,
                  ),
                  child: const Text('Use the simulated device'),
                ),
              ],
            ),
          ),
        ),
    ];
  }
}

/// Read aloud and compared with the window on the client, so it is large.
class _SessionCode extends StatelessWidget {
  const _SessionCode(this.code);

  final String code;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Session code'),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: SelectableText(
          code,
          maxLines: 1,
          style: monospace.copyWith(
            fontSize: 24,
            // High enough for a finger that copies it.
            height: 2,
            fontWeight: FontWeight.w600,
            color: context.states.onCard,
          ),
        ),
      ),
      const Text('Must be the same in the rdbg window on the client.'),
    ],
  );
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    required this.device,
    required this.onConnect,
    required this.onForget,
  });

  final FoundDevice device;
  final VoidCallback onConnect;
  final VoidCallback? onForget;

  @override
  Widget build(BuildContext context) {
    final facts = Row(
      children: [
        _Signal(device.signal),
        const SizedBox(width: Space.m),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(device.name, style: context.text.titleSmall),
              Text(
                [
                  if (device.signal case final signal?) '$signal dBm',
                  device.paired ? 'paired' : 'not paired',
                ].join(', '),
                style: context.text.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
    final buttons = [
      if (onForget case final onForget?)
        TextButton(onPressed: onForget, child: const Text('Unpair')),
      const SizedBox(width: Space.xs),
      FilledButton(
        onPressed: onConnect,
        child: Text(device.paired ? 'Connect' : 'Pair'),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.l,
        vertical: Space.m,
      ),
      child: context.hasLargeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                facts,
                const SizedBox(height: Space.s),
                Wrap(children: buttons),
              ],
            )
          : Row(
              children: [
                Expanded(child: facts),
                ...buttons,
              ],
            ),
    );
  }
}

/// How well the device is received, as four bars.
class _Signal extends StatelessWidget {
  const _Signal(this.signal);

  final int? signal;

  static const _limits = [-95, -82, -70, -58];

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 2,
      children: [
        for (final (index, limit) in _limits.indexed)
          Container(
            width: 4,
            height: 7.0 + index * 4,
            decoration: BoxDecoration(
              color: (signal ?? -999) >= limit
                  ? context.colors.primary
                  : context.colors.outlineVariant,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    ),
  );
}

class _PayloadSection extends StatefulWidget {
  const _PayloadSection({super.key});

  @override
  State<_PayloadSection> createState() => _PayloadSectionState();
}

class _PayloadSectionState extends State<_PayloadSection> {
  static const _systems = {'windows': 'Windows', 'linux': 'Linux'};
  static const _layouts = {'de': 'German', 'us': 'US'};

  String? _firing;
  String? _problem;

  Future<void> _fire(Payload payload) async {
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

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final status = state.status;
    final payloads = [
      for (final payload in state.payloads)
        if (payload.os == status?.os) payload,
    ];
    void set(String tool, String key, String value) =>
        guarded(context, state.backend.operate(tool, {key: value}));
    Widget choice(String title, Widget segments) => Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: context.text.bodySmall),
          const SizedBox(height: Space.xs),
          segments,
        ],
      ),
    );
    return Section(
      title: 'Start the agent',
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            choice(
              'Client runs',
              Segments(
                options: _systems,
                selected: status?.os,
                onSelected: (os) => set('set_mode', 'os', os),
              ),
            ),
            choice(
              'Keyboard',
              Segments(
                options: _layouts,
                selected: status?.layout,
                onSelected: (layout) => set('set_layout', 'layout', layout),
              ),
            ),
            const SizedBox(height: Space.xs),
            if (status != null && payloads.isEmpty)
              Text(
                status.cardPresent
                    ? 'The device has no payload for this system.'
                    : 'The device has no SD card, so there are no payloads.',
              ),
            for (final (index, payload) in payloads.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: _PayloadButton(
                  name: payload.name,
                  action:
                      'Type on ${_systems[status!.os]}, '
                      '${_layouts[status.layout]} keyboard',
                  isMain: index == 0,
                  isTyping: _firing == payload.id,
                  onPressed: _firing == null ? () => _fire(payload) : null,
                ),
              ),
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs, bottom: Space.s),
                child: Note('The device refused: $problem'),
              ),
            for (final (icon, text) in const [
              (
                Icons.keyboard_outlined,
                'The keyboard must be the one the client uses. With the wrong '
                    'one the device types garbage and still presses Enter.',
              ),
              (
                Icons.desktop_windows_outlined,
                'The desktop of the client must be unlocked and in front.',
              ),
              (
                Icons.verified_user_outlined,
                'If the client asks for administrator rights, you or its owner '
                    'answer there.',
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(top: Space.s),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      icon,
                      size: 20,
                      color: context.colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: Space.m),
                    Expanded(child: Text(text, style: context.text.bodySmall)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Says what will be started and, below, what the device will do for it.
class _PayloadButton extends StatelessWidget {
  const _PayloadButton({
    required this.name,
    required this.action,
    required this.isMain,
    required this.isTyping,
    required this.onPressed,
  });

  final String name;
  final String action;
  final bool isMain;
  final bool isTyping;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final content = SizedBox(
      width: double.infinity,
      child: Row(
        children: [
          SizedBox.square(
            dimension: 24,
            child: Center(
              child: isTyping
                  ? Busy(size: 20, color: context.colors.onSurface)
                  : const Icon(Icons.play_arrow_rounded, size: 24),
            ),
          ),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name),
                const SizedBox(height: 2),
                Text(
                  isTyping ? 'Typing' : action,
                  style: TextStyle(
                    fontSize: context.text.labelMedium!.fontSize,
                    fontWeight: context.text.labelMedium!.fontWeight,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    const padding = EdgeInsets.symmetric(horizontal: Space.m, vertical: 10);
    void press() {
      context.thud();
      onPressed!();
    }

    return isMain
        ? FilledButton(
            style: FilledButton.styleFrom(padding: padding),
            onPressed: onPressed == null ? null : press,
            child: content,
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(padding: padding),
            onPressed: onPressed == null ? null : press,
            child: content,
          );
  }
}

class _AgentSection extends StatelessWidget {
  const _AgentSection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final agent = state.agent;
    if (agent == null) return const SizedBox.shrink();
    return Section(
      title: 'Client',
      child: Panel(
        child: Column(
          children: [
            Fact('Name', SelectableText(agent.name)),
            Fact('System', Text('${agent.osVersion}, ${agent.arch}')),
            Fact('User', Text('${agent.user}, ${agent.rights}')),
            Fact('Shells', Text(agent.shells.join(', '))),
          ],
        ),
      ),
    );
  }
}

class _StatusSection extends StatelessWidget {
  const _StatusSection();

  Future<void> _changeImage(BuildContext context, String current) async {
    final backend = AppScope.read(context).backend;
    final image = await askText(
      context,
      title: 'Drive image',
      note:
          'agent, none, or the name of an image on the SD card. The drive '
          'disappears from the client and comes back.',
      action: 'Present',
      initial: current,
    );
    if (image == null || !context.mounted) return;
    await guarded(context, backend.operate('set_msc_image', {'image': image}));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final status = state.status;
    return Section(
      title: 'Device',
      action: TextButton(
        onPressed: () => guarded(context, state.backend.call('refresh_status')),
        child: const Text('Refresh'),
      ),
      child: Panel(
        child: status == null
            ? const Text('Waiting for the device to answer.')
            : Column(
                children: [
                  Fact('Name', Text(state.device!.name)),
                  Fact('Firmware', Text(status.firmware)),
                  Fact(
                    'SD card',
                    Text(status.cardPresent ? 'inserted' : 'missing'),
                  ),
                  Fact(
                    'Drive',
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      children: [
                        Text(status.image),
                        TextButton(
                          onPressed: () => _changeImage(context, status.image),
                          child: const Text('Change'),
                        ),
                      ],
                    ),
                  ),
                  Fact(
                    'Serial port',
                    Text(
                      status.agentConnected
                          ? 'opened by the agent'
                          : 'not in use',
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
