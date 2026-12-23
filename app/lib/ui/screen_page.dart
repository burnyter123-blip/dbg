import 'dart:math';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../screen/remote_screen.dart';
import '../settings.dart';
import 'common.dart';
import 'edges.dart';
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
              builder: (context, size) => _buildView(
                context,
                agent,
                size.maxHeight - MediaQuery.paddingOf(context).vertical,
              ),
            ),
    );
  }

  Widget _buildOff(BuildContext context, AgentInfo agent) => PageFrame(
    child: Missing(
      [
        ?_screen.problem,
        'See the screen of ${agent.name} and use its mouse from here. The '
            'picture comes over Bluetooth: it can be coarse while things move '
            'and gets sharp when they stand still. It stops when you leave '
            'this page.',
      ].join('\n\n'),
      icon: Icons.desktop_windows_outlined,
      action: FilledButton(
        onPressed: () {
          context.tick();
          _screen.start();
        },
        child: const Text('Show the screen'),
      ),
    ),
  );

  Widget _buildView(BuildContext context, AgentInfo agent, double height) {
    final surface = Expanded(child: _buildSurface(context, agent));
    final keyboard = Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: KeyboardInput(key: _keyboardKey, sender: _keys, isCompact: true),
    );
    if (widget.isFullScreen) {
      return Theme(
        // Nothing next to the picture should be brighter than it.
        data: buildTheme(
          Brightness.dark,
          touch: true,
          contrast: MediaQuery.highContrastOf(context),
        ),
        child: Builder(
          builder: (context) => Column(
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    surface,
                    Material(
                      color: context.colors.surface,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(Space.xs),
                        child: Column(children: _touchTools()),
                      ),
                    ),
                  ],
                ),
              ),
              if (_hasKeyboard)
                Material(color: context.colors.surface, child: keyboard),
            ],
          ),
        ),
      );
    }
    final hasBars = !(_hasKeyboard && height < 260);
    final isOneLine =
        !context.isPhone || MediaQuery.sizeOf(context).width >= 700;
    return Padding(
      padding: MediaQuery.paddingOf(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasBars) _buildFacts(context, hasTools: isOneLine),
          surface,
          if (_hasKeyboard) keyboard,
          if (hasBars && !isOneLine)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.s,
                vertical: Space.xs,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: _phoneTools(context),
              ),
            ),
        ],
      ),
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
          isBlocking: true,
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
  Widget _buildFacts(BuildContext context, {required bool hasTools}) {
    final image = _screen.picture?.image;
    final speed =
        '${_screen.framesPerSecond.toStringAsFixed(1)} fps,  '
        '${formatSize(_screen.bytesPerSecond)}/s';
    final facts = Text(
      image == null ? speed : '$speed\n${image.width} × ${image.height}',
      maxLines: context.hasLargeText ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.right,
      style: context.text.labelSmall!.copyWith(
        color: context.colors.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    Widget choice(Widget button) => Flexible(
      flex: 3,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 136),
        child: button,
      ),
    );
    final choices = [
      if (_screen.screens.length > 1) ...[
        choice(
          Choice(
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
        const SizedBox(width: Space.s),
      ],
      choice(
        Choice(
          tooltip: 'Picture',
          value: AppScope.read(context).settings.screenQuality,
          options: {
            for (final quality in ScreenQuality.values) quality: quality.title,
          },
          onChanged: (quality) => _screen.quality = quality,
        ),
      ),
    ];
    if (context.hasLargeText && !hasTools) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.m,
          vertical: Space.xs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: choices),
            facts,
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.l, Space.xs),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                if (hasTools) ...[
                  if (context.isPhone)
                    ..._phoneTools(context)
                  else ...[
                    Flexible(
                      flex: 2,
                      child: OutlinedButton(
                        onPressed: _screen.stop,
                        child: const Text(
                          'Stop the view',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.xs),
                    Flexible(flex: 3, child: _buildCaptureButton()),
                  ],
                  const SizedBox(width: Space.s),
                ],
                ...choices,
              ],
            ),
          ),
          const SizedBox(width: Space.s),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: facts,
          ),
        ],
      ),
    );
  }

  List<Widget> _phoneTools(BuildContext context) => [
    IconButton(
      tooltip: 'Stop the view',
      color: context.states.bad,
      style: IconButton.styleFrom(
        backgroundColor: context.states.badContainer,
        foregroundColor: context.states.bad,
      ),
      icon: const Icon(Icons.stop_rounded),
      onPressed: _screen.stop,
    ),
    ..._touchTools(),
  ];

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
          maxLines: 1,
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
        context.tick();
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
          scrollable: true,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (gesture, effect) in const [
                ('Tap', 'left click'),
                ('Tap twice', 'double click'),
                ('Press long', 'right click'),
                (
                  'Move one finger',
                  'drag, or move the pointer, as chosen with the hand button',
                ),
                ('Pinch', 'enlarge the picture'),
                (
                  'Move two fingers',
                  'scroll on the PC, or move the picture while it is enlarged',
                ),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.m),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(gesture, style: context.text.titleSmall),
                      Text(effect, style: context.text.bodySmall),
                    ],
                  ),
                ),
            ],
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

/// A text over the picture.
class _Overlay extends StatelessWidget {
  const _Overlay(this.text, {this.isBlocking = false});

  final String text;

  /// The picture is an old one and takes no input.
  final bool isBlocking;

  @override
  Widget build(BuildContext context) {
    // Gets smaller rather than hiding the end of the text.
    final card = LayoutBuilder(
      builder: (context, size) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Container(
          margin: const EdgeInsets.all(Space.l),
          padding: const EdgeInsets.all(Space.l),
          constraints: BoxConstraints(
            maxWidth: min(420, size.maxWidth - 2 * Space.l),
          ),
          decoration: BoxDecoration(
            color: isBlocking
                ? context.states.elevated
                : context.colors.surfaceContainer,
            borderRadius: const BorderRadius.all(Corner.panel),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isBlocking) ...[
                Icon(
                  Icons.lock_person_outlined,
                  color: context.states.onElevated,
                ),
                const SizedBox(width: Space.m),
              ],
              Flexible(
                child: Text(
                  text,
                  style: isBlocking
                      ? context.text.titleSmall!.copyWith(
                          color: context.states.onElevated,
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      liveRegion: true,
      child: isBlocking
          ? ColoredBox(color: const Color(0xB3000000), child: card)
          : card,
    );
  }
}
