import 'package:flutter/material.dart';

import '../app_state.dart';
import '../screen/remote_screen.dart';
import '../settings.dart';
import 'common.dart';
import 'hid_input.dart';
import 'keyboard_input.dart';
import 'screen_surface.dart';
import 'theme.dart';

/// The client's screen, live, and the operator's pointer on it.
class ScreenPage extends StatefulWidget {
  const ScreenPage({
    super.key,
    required this.isVisible,
    required this.isFullScreen,
    required this.setFullScreen,
    required this.openDevicePage,
  });

  final bool isVisible;

  /// Whether the view has the whole phone to itself.
  final bool isFullScreen;
  final ValueChanged<bool> setFullScreen;
  final VoidCallback openDevicePage;

  @override
  State<ScreenPage> createState() => _ScreenPageState();
}

class _ScreenPageState extends State<ScreenPage> {
  late final RemoteScreen _screen = AppScope.read(context).screen;
  late final _keys = HidSender(
    AppScope.read(context).backend,
    onProblem: (message) {
      if (mounted) showMessage(context, message);
    },
  );
  late final AppLifecycleListener _lifecycle;
  final _captureFocus = FocusNode(debugLabel: 'screen keyboard capture');

  // Kept when a rotated phone gets another layout.
  final _surfaceKey = GlobalKey();
  final _keyboardKey = GlobalKey();
  bool _holdsWhileDragging = true;
  bool _hasKeyboard = false;
  String? _shownProblem;

  @override
  void initState() {
    super.initState();
    _screen.addListener(_onScreen);
    _lifecycle = AppLifecycleListener(
      onInactive: _screen.pointer.release,
      onHide: _screen.pause,
      onShow: () {
        if (widget.isVisible) _screen.resume();
      },
    );
  }

  @override
  void didUpdateWidget(ScreenPage old) {
    super.didUpdateWidget(old);
    if (!widget.isVisible && _captureFocus.hasFocus) _captureFocus.unfocus();
  }

  @override
  void dispose() {
    _screen.removeListener(_onScreen);
    _lifecycle.dispose();
    _captureFocus.dispose();
    super.dispose();
  }

  void _onScreen() {
    if (_screen.phase == ScreenPhase.running) {
      final problem = _screen.problem;
      if (problem != null && problem != _shownProblem) {
        showMessage(context, problem);
      }
      _shownProblem = problem;
    }
    if (_screen.phase != ScreenPhase.off) return;
    _hasKeyboard = false;
    if (widget.isFullScreen) widget.setFullScreen(false);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final agent = state.agent;
    if (agent == null) {
      return NoAgent(
        openDevicePage: widget.openDevicePage,
        note: 'The Input page works without it.',
      );
    }
    return ListenableBuilder(
      listenable: _screen,
      builder: (context, _) => _screen.phase == ScreenPhase.off
          ? _buildOff(context, agent)
          : LayoutBuilder(
              builder: (context, size) =>
                  _buildView(context, agent, size.maxHeight),
            ),
    );
  }

  Widget _buildOff(BuildContext context, AgentInfo agent) => Missing(
    [
      ?_screen.problem,
      'See the screen of ${agent.name} and use its mouse from here. The '
          'picture comes over Bluetooth: it can be coarse while things move and '
          'gets sharp when they stand still. It stops when you leave this page.',
    ].join('\n\n'),
    action: FilledButton(
      onPressed: _screen.start,
      child: const Text('Show the screen'),
    ),
  );

  Widget _buildView(BuildContext context, AgentInfo agent, double height) {
    final isCramped = height < 260;
    final surface = Expanded(child: _buildSurface(context, agent));
    final keyboard = Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: KeyboardInput(key: _keyboardKey, sender: _keys, isCompact: true),
    );
    if (widget.isFullScreen) {
      return Column(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                surface,
                SingleChildScrollView(child: Column(children: _touchTools())),
              ],
            ),
          ),
          if (_hasKeyboard) keyboard,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!(_hasKeyboard && isCramped)) ...[
          _buildBar(context),
          const Divider(),
        ],
        surface,
        if (_hasKeyboard) keyboard,
      ],
    );
  }

  Widget _buildSurface(BuildContext context, AgentInfo agent) => Stack(
    fit: StackFit.expand,
    children: [
      KeyCapture(
        focusNode: _captureFocus,
        sender: _keys,
        child: ScreenSurface(
          key: _surfaceKey,
          screen: _screen,
          holdsWhileDragging: _holdsWhileDragging,
          onMouseDown: _captureFocus.requestFocus,
        ),
      ),
      if (_screen.isHidden)
        const _Overlay(
          'The PC shows a confirmation prompt or the lock screen. The person '
          'at the PC has to answer it.',
        )
      else if (_screen.phase == ScreenPhase.starting)
        _Overlay(
          agent.isWindows
              ? 'Starting the view.'
              : 'Starting the view. If ${agent.name} asks whether its screen '
                    'may be shared, someone at the PC has to choose a screen '
                    'and allow it.',
        )
      else if (_screen.picture == null)
        const _Overlay('Waiting for the first picture.'),
    ],
  );

  /// The facts have their own fixed place: a bar that changes its height would
  /// change the size of the picture, too.
  Widget _buildBar(BuildContext context) {
    final image = _screen.picture?.image;
    final facts = Text(
      [
        if (image != null) '${image.width} × ${image.height}',
        '${_screen.framesPerSecond.toStringAsFixed(1)} fps',
        '${formatSize(_screen.bytesPerSecond)}/s',
      ].join(',  '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.text.bodySmall,
    );
    const widest = BoxConstraints(maxWidth: 130);
    final choices = [
      if (_screen.screens.length > 1)
        ConstrainedBox(
          constraints: widest,
          child: _Choice(
            tooltip: 'Screen',
            value: _screen.selected!,
            options: {
              for (final screen in _screen.screens)
                screen.index: screen.name.isEmpty
                    ? 'Screen ${screen.index + 1}'
                    : screen.name,
            },
            onChanged: _screen.select,
          ),
        ),
      ConstrainedBox(
        constraints: widest,
        child: _Choice(
          tooltip: 'Picture',
          value: AppScope.read(context).settings.screenQuality,
          options: {
            for (final quality in ScreenQuality.values) quality: quality.title,
          },
          onChanged: (quality) => _screen.quality = quality,
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Align(alignment: Alignment.centerRight, child: facts),
      ),
      const SizedBox(width: 8),
    ];
    final tools = context.isPhone
        ? [
            IconButton(
              tooltip: 'Stop the view',
              icon: const Icon(Icons.stop),
              onPressed: _screen.stop,
            ),
            ..._touchTools(),
          ]
        : [
            Flexible(
              child: OutlinedButton(
                onPressed: _screen.stop,
                child: const Text(
                  'Stop the view',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(child: _buildCaptureButton()),
          ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: MediaQuery.sizeOf(context).width >= 700
          ? Row(
              children: [
                ...tools,
                Expanded(flex: 3, child: Row(children: choices)),
              ],
            )
          : Column(
              children: [
                Row(children: tools),
                Row(children: choices),
              ],
            ),
    );
  }

  Widget _buildCaptureButton() => ListenableBuilder(
    listenable: _captureFocus,
    // Not focusable: Space and Enter must reach the client.
    builder: (context, _) => ExcludeFocus(
      child: TextButton(
        onPressed: _captureFocus.hasFocus
            ? _captureFocus.unfocus
            : _captureFocus.requestFocus,
        child: Text(
          _captureFocus.hasFocus
              ? 'Stop sending keys (right Ctrl)'
              : 'Send my keys',
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ),
  );

  List<Widget> _touchTools() => [
    IconButton(
      tooltip: _holdsWhileDragging
          ? 'One finger drags with the left button'
          : 'One finger moves the pointer',
      icon: Icon(
        _holdsWhileDragging
            ? Icons.pan_tool_alt_outlined
            : Icons.near_me_outlined,
      ),
      onPressed: () {
        setState(() => _holdsWhileDragging = !_holdsWhileDragging);
        showMessage(
          context,
          _holdsWhileDragging
              ? 'One finger now drags with the left button held.'
              : 'One finger now moves the pointer without a button.',
        );
      },
    ),
    IconButton(
      tooltip: 'Keyboard',
      isSelected: _hasKeyboard,
      icon: const Icon(Icons.keyboard_outlined),
      onPressed: () => setState(() => _hasKeyboard = !_hasKeyboard),
    ),
    IconButton(
      tooltip: 'Show the whole screen',
      icon: const Icon(Icons.fit_screen_outlined),
      onPressed: _screen.view?.isZoomed ?? false ? _screen.showAll : null,
    ),
    IconButton(
      tooltip: 'How to use the picture',
      icon: const Icon(Icons.help_outline),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          content: const SingleChildScrollView(
            child: Text(
              'Tap: left click\n'
              'Tap twice: double click\n'
              'Press long: right click\n'
              'Move one finger: drag, or move the pointer, as chosen with the '
              'hand button\n'
              'Pinch: enlarge the picture\n'
              'Move two fingers: scroll on the PC, or move the picture while '
              'it is enlarged',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    ),
    IconButton(
      tooltip: widget.isFullScreen ? 'Leave full screen' : 'Full screen',
      icon: Icon(
        widget.isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
      ),
      onPressed: () => widget.setFullScreen(!widget.isFullScreen),
    ),
  ];
}

/// A button that names the current choice and opens the others.
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.tooltip,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String tooltip;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    tooltip: tooltip,
    initialValue: value,
    onSelected: onChanged,
    itemBuilder: (_) => [
      for (final MapEntry(:key, :value) in options.entries)
        PopupMenuItem(value: key, child: Text(value)),
    ],
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 4, 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(options[value]!, overflow: TextOverflow.ellipsis),
          ),
          const Icon(Icons.arrow_drop_down, size: 20),
        ],
      ),
    ),
  );
}

/// A text over the picture.
class _Overlay extends StatelessWidget {
  const _Overlay(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(14),
      constraints: const BoxConstraints(maxWidth: 420),
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border.all(color: context.colors.outline),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text),
    ),
  );
}
