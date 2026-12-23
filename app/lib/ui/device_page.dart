import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/backend.dart';
import '../link/device_link.dart';
import 'common.dart';
import 'theme.dart';

class DevicePage extends StatelessWidget {
  const DevicePage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (state.problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    problem,
                    style: TextStyle(color: context.states.bad),
                  ),
                ),
              if (state.connectionNote case final note?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(note, style: context.text.bodySmall),
                ),
              switch (state.phase) {
                LinkPhase.disconnected => const _Connect(),
                LinkPhase.connecting => const _Connecting(),
                LinkPhase.connected => const _Connected(),
              },
            ],
          ),
        ),
      ),
    );
  }
}

class _Connecting extends StatelessWidget {
  const _Connecting();

  @override
  Widget build(BuildContext context) {
    final device = AppScope.of(context).device!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text('Connecting to ${device.name}')),
          ],
        ),
        if (context.isPhone && !device.paired)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
              'Android asks for a pairing code: enter the six digits on the '
              'display of the device. If no window opens, look in the '
              'notifications.',
            ),
          ),
      ],
    );
  }
}

class _Connect extends StatefulWidget {
  const _Connect();

  @override
  State<_Connect> createState() => _ConnectState();
}

class _ConnectState extends State<_Connect> {
  StreamSubscription<List<FoundDevice>>? _scan;
  List<FoundDevice> _found = const [];
  Object? _problem;
  late final _lifecycle = AppLifecycleListener(onHide: _stopScan);

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _scan?.cancel();
    super.dispose();
  }

  void _stopScan() {
    _scan?.cancel();
    setState(() => _scan = null);
  }

  void _toggleScan() {
    if (_scan != null) return _stopScan();
    setState(() {
      _problem = null;
      _scan = AppScope.read(context).bluetooth.scan().listen(
        (found) => setState(() => _found = found),
        onError: (Object error) => setState(() {
          _problem = error;
          _scan = null;
        }),
      );
    });
  }

  Future<void> _connect(DeviceTransport transport, FoundDevice device) {
    _scan?.cancel();
    _scan = null;
    // This list is gone by the time the device asks.
    final navigator = Navigator.of(context);
    return AppScope.read(
      context,
    ).connect(transport, device, () => _askPasskey(navigator.context));
  }

  static Future<int?> _askPasskey(BuildContext context) async {
    final text = await askText(
      context,
      title: 'Pair with the device',
      note: 'Enter the six digits on the display of the device.',
      action: 'Pair',
      keyboard: TextInputType.number,
    );
    return text == null ? null : int.tryParse(text.replaceAll(' ', ''));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final simulator = state.simulator;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Section(
          title: 'Devices nearby',
          action: OutlinedButton(
            onPressed: _toggleScan,
            child: Text(_scan == null ? 'Scan' : 'Stop scanning'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_problem case final problem?) ...[
                Text('$problem', style: TextStyle(color: context.states.bad)),
                if (problem is PermissionException) ...[
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: state.platform.openAppSettings,
                    child: const Text('Open the app settings'),
                  ),
                ],
              ] else if (_found.isEmpty)
                Text(
                  _scan == null
                      ? 'Plug the device into the client and scan for it. Its '
                            'name is on its display.'
                      : 'Scanning. The device shows its name on its display.',
                ),
              for (final device in _found)
                _DeviceRow(
                  device: device,
                  onConnect: () => _connect(state.bluetooth, device),
                  onForget: device.paired
                      ? () async {
                          try {
                            await state.bluetooth.forget(device);
                          } on LinkException catch (problem) {
                            if (context.mounted) {
                              showMessage(context, problem.message);
                            }
                          }
                        }
                      : null,
                ),
            ],
          ),
        ),
        if (simulator != null)
          Section(
            title: 'Development',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The simulated device needs no hardware. Its agent is real: '
                  'commands run on this ${context.host}'
                  '${context.isPhone ? ', with the rights of this app' : ''}.',
                ),
                const SizedBox(height: 10),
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
      ],
    );
  }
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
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
        if (onForget case final onForget?)
          TextButton(onPressed: onForget, child: const Text('Unpair')),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: onConnect,
          child: Text(device.paired ? 'Connect' : 'Pair'),
        ),
      ],
    ),
  );
}

class _Connected extends StatefulWidget {
  const _Connected();

  @override
  State<_Connected> createState() => _ConnectedState();
}

class _ConnectedState extends State<_Connected> {
  /// Keeps its state when a rotated phone gets another layout.
  final _payloads = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final left = [_PayloadSection(key: _payloads), const _AgentSection()];
    const right = [_StatusSection()];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (context.isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: Column(children: left)),
              const SizedBox(width: 32),
              const Expanded(flex: 2, child: Column(children: right)),
            ],
          )
        else ...[
          ...left,
          ...right,
        ],
        OutlinedButton(
          onPressed: state.disconnect,
          child: const Text('Disconnect'),
        ),
      ],
    );
  }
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
    return Section(
      title: 'Start the agent',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Fact(
            'Client runs',
            _Choice(
              options: _systems,
              selected: status?.os,
              onSelected: (os) => set('set_mode', 'os', os),
            ),
          ),
          Fact(
            'Keyboard',
            _Choice(
              options: _layouts,
              selected: status?.layout,
              onSelected: (layout) => set('set_layout', 'layout', layout),
            ),
          ),
          const SizedBox(height: 8),
          if (status != null && payloads.isEmpty)
            Text(
              status.cardPresent
                  ? 'The device has no payload for this system.'
                  : 'The device has no SD card, so there are no payloads.',
            ),
          for (final payload in payloads)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(payload.name),
                  const SizedBox(height: 4),
                  FilledButton(
                    onPressed: _firing == null ? () => _fire(payload) : null,
                    child: Text(
                      _firing == payload.id
                          ? 'Typing'
                          : 'Type on ${_systems[status!.os]}, '
                                '${_layouts[status.layout]} keyboard',
                    ),
                  ),
                ],
              ),
            ),
          if (_problem case final problem?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'The device refused: $problem',
                style: TextStyle(color: context.states.bad),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'The keyboard must be the one the client uses. With the wrong one '
            'the device types garbage and still presses Enter. The desktop of '
            'the client must be unlocked and in front. If the client asks for administrator '
            'rights, you or its owner answer there.',
            style: context.text.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final Map<String, String> options;
  final String? selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => SegmentedButton<String>(
    showSelectedIcon: false,
    emptySelectionAllowed: true,
    segments: [
      for (final MapEntry(:key, :value) in options.entries)
        ButtonSegment(value: key, label: Text(value)),
    ],
    selected: {?selected},
    onSelectionChanged: selected == null
        ? null
        : (selection) {
            // Tapping the current one gives an empty selection.
            if (selection.isNotEmpty) onSelected(selection.first);
          },
  );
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
      child: Column(
        children: [
          Fact('Name', SelectableText(agent.name)),
          Fact('System', Text('${agent.osVersion}, ${agent.arch}')),
          Fact('User', Text('${agent.user}, ${agent.rights}')),
          Fact('Shells', Text(agent.shells.join(', '))),
          Fact(
            'Session code',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(agent.sessionCode, style: monospace),
                Text(
                  'Must be the same in the rdbg window on the client.',
                  style: context.text.bodySmall,
                ),
              ],
            ),
          ),
        ],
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
    );
  }
}
