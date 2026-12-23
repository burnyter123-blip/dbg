import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../link/device_link.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// Looks for dongles and connects to one.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.isVisible});

  final bool isVisible;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  /// A dongle that is not found by then is not plugged in.
  static const _searchTime = Duration(minutes: 2);

  StreamSubscription<List<FoundDevice>>? _search;
  Timer? _searchEnd;
  List<FoundDevice> _found = const [];
  Object? _problem;

  /// The search goes on when the operator comes back.
  bool _isPaused = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _pause, onShow: _resume);
    if (widget.isVisible) _start();
  }

  @override
  void didUpdateWidget(ConnectPage old) {
    super.didUpdateWidget(old);
    if (widget.isVisible == old.isVisible) return;
    widget.isVisible ? _resume() : _pause();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _searchEnd?.cancel();
    _search?.cancel();
    super.dispose();
  }

  void _start() {
    if (AppScope.read(context).phase != LinkPhase.disconnected) return;
    _isPaused = false;
    _problem = null;
    _searchEnd = Timer(_searchTime, () => setState(_stop));
    _search = AppScope.read(context).bluetooth.scan().listen(
      (found) => setState(() => _found = found),
      onError: (Object error) => setState(() {
        _problem = error;
        _stop();
      }),
      onDone: () => setState(_stop),
    );
  }

  void _stop() {
    _searchEnd?.cancel();
    _search?.cancel();
    _search = null;
  }

  void _pause() {
    if (_search == null) return;
    _isPaused = true;
    _stop();
  }

  void _resume() {
    if (_isPaused && widget.isVisible && _search == null) setState(_start);
  }

  Future<void> _connect(DeviceTransport transport, FoundDevice device) async {
    context.tick();
    setState(() {
      _stop();
      _isPaused = false;
      _problem = null;
    });
    final state = AppScope.read(context);
    final host = context;
    await state.connect(transport, device, _askPasskey);
    if (!host.mounted) return;
    if (state.phase == LinkPhase.connected) host.thud();
    if (state.phase == LinkPhase.disconnected && mounted) setState(_start);
  }

  Future<int?> _askPasskey() async {
    final text = await askText(
      context,
      title: 'Pair with the dongle',
      note: 'Enter the six digits on the display of the dongle.',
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
    return PageFrame(
      page: AppPage.first,
      bar: const [Spacer()],
      header: HeaderRow(
        start: const SizedBox.shrink(),
        end: Row(
          spacing: 10,
          children: [
            if (state.activity.isNotEmpty)
              RoundButton(
                icon: AppPage.activity.icon,
                tooltip: 'Activity',
                onPressed: () => context.pages.open(AppPage.activity),
              ),
            RoundButton(
              icon: AppPage.settings.icon,
              tooltip: 'Settings',
              onPressed: () => context.pages.open(AppPage.settings),
            ),
          ],
        ),
      ),
      child: PageScroll(
        maxWidth: 460,
        children: state.phase == LinkPhase.connecting
            ? _buildConnecting(context, state)
            : _buildSearch(context, state),
      ),
    );
  }

  List<Widget> _buildConnecting(BuildContext context, AppState state) => [
    PageIntro(
      title: 'Connecting to ${state.device!.name}',
      text: context.isPhone && !state.device!.paired
          ? 'Android asks for a pairing code: enter the six digits on the '
                'display of the dongle. If no window opens, look in the '
                'notifications.'
          : null,
    ),
    const _Progress('This can take a few seconds'),
  ];

  List<Widget> _buildSearch(BuildContext context, AppState state) {
    final simulator = state.simulator;
    final problem = _problem;
    return [
      const PageIntro(
        title: 'Connect a device',
        text: 'Plug the dongle into the PC. It shows its name on the display.',
      ),
      if (state.problem case final problem?)
        Inset(top: 20, child: Note(problem)),
      if (problem != null)
        Inset(
          top: 20,
          child: Note(
            '$problem',
            action: problem is PermissionException
                ? Pill(
                    label: 'Open the app settings',
                    isMain: true,
                    onPressed: state.platform.openAppSettings,
                  )
                : null,
          ),
        ),
      if (_found.isNotEmpty) ...[
        const Heading('Nearby', top: 34),
        for (final device in _found)
          _DeviceLine(
            key: ValueKey(device.id),
            device: device,
            onConnect: () => _connect(state.bluetooth, device),
            onForget: () => _forget(device),
          ),
      ],
      if (_search != null)
        _Progress(
          _found.isEmpty ? 'Searching' : 'Still searching',
          onStop: () => setState(_stop),
        )
      else
        Inset(
          top: 28,
          child: OutlinedButton(
            onPressed: () {
              context.tick();
              setState(_start);
            },
            child: const FitText('Search again'),
          ),
        ),
      if (simulator != null) ...[
        const Heading('Development', top: 34),
        LineButton(
          icon: Lucide.plug,
          title: 'Use the simulated device',
          subtitle:
              'Needs no dongle. Its agent is real: commands run on this '
              '${context.host}'
              '${context.isPhone ? ', with the rights of this app' : ''}.',
          wraps: true,
          onTap: () async =>
              _connect(simulator, (await simulator.scan().first).single),
        ),
      ],
    ];
  }
}

class _Progress extends StatelessWidget {
  const _Progress(this.text, {this.onStop});

  final String text;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) => Inset(
    top: 8,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: context.isTouch ? touchTarget : 38,
      ),
      child: Row(
        children: [
          const Busy(),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: context.text.bodyMedium!.copyWith(
                color: context.palette.mute,
              ),
            ),
          ),
          if (onStop case final onStop?)
            Transform.translate(
              offset: const Offset(12, 0),
              child: TextButton(
                onPressed: onStop,
                child: Text(
                  'Stop searching',
                  style: TextStyle(color: context.palette.mute),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _DeviceLine extends StatelessWidget {
  const _DeviceLine({
    super.key,
    required this.device,
    required this.onConnect,
    required this.onForget,
  });

  final FoundDevice device;
  final VoidCallback onConnect;
  final VoidCallback onForget;

  static String? _signal(int? signal) => switch (signal) {
    null => null,
    >= -65 => 'strong signal',
    >= -80 => 'good signal',
    _ => 'weak signal',
  };

  @override
  Widget build(BuildContext context) => LineButton(
    icon: Lucide.plug,
    title: device.name,
    subtitle: [
      device.paired ? 'Paired' : 'New',
      ?_signal(device.signal),
    ].join(', '),
    end: device.paired
        ? Builder(
            builder: (context) => IconButton(
              tooltip: 'Actions for ${device.name}',
              icon: const Icon(Lucide.ellipsis, size: 18),
              onPressed: () => showMenuOf(
                context,
                title: device.name,
                subtitle: device.signal == null
                    ? null
                    : 'Signal ${device.signal} dBm',
                entries: [
                  MenuEntry('Connect', onConnect, icon: Lucide.plug),
                  MenuEntry(
                    'Unpair',
                    onForget,
                    icon: Lucide.trash2,
                    isDestructive: true,
                  ),
                ],
              ),
            ),
          )
        : null,
    onTap: onConnect,
  );
}
