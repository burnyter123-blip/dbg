import 'dart:math';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../screen/remote_screen.dart';
import '../screen/screen_view.dart';
import '../settings.dart';
import 'connection_state.dart';
import 'format.dart';
import 'frame.dart';
import 'hid_input.dart';
import 'icons.dart';
import 'keyboard_input.dart';
import 'navigation.dart';
import 'scope.dart';
import 'screen_surface.dart';
import 'theme.dart';
import 'widgets.dart';

/// The PC's screen, live, and the operator's pointer on it.
class ScreenPage extends StatefulWidget {
  const ScreenPage({super.key, required this.isVisible});

  final bool isVisible;

  @override
  State<ScreenPage> createState() => _ScreenPageState();
}

class _ScreenPageState extends State<ScreenPage> {
  late final RemoteScreen _screen = AppScope.read(context).screen;
  late final _sender = HidSender(
    AppScope.read(context).backend,
    onProblem: (message) {
      if (mounted) showMessage(context, message);
    },
  );
  late final KeyboardModel _keyboard;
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
    _keyboard = KeyboardModel(_sender);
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
    _keyboard.dispose();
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
    context.pages.setFullScreen(false);
  }

  @override
  Widget build(BuildContext context) {
    final agent = AppScope.of(context).agent;
    if (agent == null) return const NoAgent(page: AppPage.screen);
    return ListenableBuilder(
      listenable: _screen,
      builder: (context, _) => _screen.phase == ScreenPhase.off
          ? _buildOff(context, agent)
          : context.isPhone && Pages.of(context).isFullScreen
          ? _buildFullScreen(context, agent)
          : PageFrame(
              page: AppPage.screen,
              hasBlur: false,
              stopsAbove: true,
              action: RoundButton(
                icon: Lucide.maximize,
                tooltip: 'Full screen',
                onPressed: _toggleFullScreen,
              ),
              bar: _buildBar(context),
              child: LayoutBuilder(
                builder: (context, size) =>
                    _buildView(context, agent, size.maxHeight),
              ),
            ),
    );
  }

  Widget _buildOff(BuildContext context, AgentInfo agent) => PageFrame(
    page: AppPage.screen,
    child: Missing(
      title: 'See the screen',
      text: [
        ?_screen.problem,
        'Watch ${agent.name} and use its mouse from here. The picture comes '
            'over Bluetooth: it can be coarse while things move and gets sharp '
            'when they stand still. It stops when you leave this page.',
      ].join('\n\n'),
      actions: [
        FilledButton(
          onPressed: () {
            context.tick();
            _screen.start();
          },
          child: const FitText('Show the screen'),
        ),
      ],
    ),
  );

  void _toggleFullScreen() =>
      context.pages.setFullScreen(!Pages.of(context).isFullScreen);

  Widget _buildView(BuildContext context, AgentInfo agent, double height) {
    final bars = MediaQuery.paddingOf(context);
    final surface = Expanded(child: _buildSurface(context, agent));
    if (context.isWide) {
      return Column(
        children: [surface, if (_hasKeyboard) _buildKeyboard(context)],
      );
    }
    final hasSideTools =
        context.isLow &&
        MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    // An on-screen keyboard takes most of the page.
    final hasTools = !(_hasKeyboard && height - bars.vertical < 320);
    return Padding(
      padding: bars.copyWith(top: bars.top + (context.isLow ? 0 : 6)),
      child: Column(
        children: [
          if (hasSideTools)
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [surface, if (hasTools) _buildRail(context)],
              ),
            )
          else
            surface,
          if (_hasKeyboard) _buildKeyboard(context),
          if (!hasSideTools && hasTools) _buildBottomBar(context),
        ],
      ),
    );
  }

  Widget _buildFullScreen(BuildContext context, AgentInfo agent) => Theme(
    // Nothing next to the picture should be brighter than it.
    data: buildTheme(
      Brightness.dark,
      touch: true,
      contrast: MediaQuery.highContrastOf(context),
    ),
    child: Builder(
      builder: (context) => ColoredBox(
        color: context.palette.page,
        child: Column(
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _buildSurface(context, agent)),
                  _buildRail(context),
                ],
              ),
            ),
            if (_hasKeyboard) _buildKeyboard(context),
          ],
        ),
      ),
    ),
  );

  Widget _buildKeyboard(BuildContext context) => Padding(
    key: _keyboardKey,
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        KeyStrip(model: _keyboard),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TypeLine(model: _keyboard, autofocus: true),
        ),
      ],
    ),
  );

  String get _speed => '${_screen.framesPerSecond.toStringAsFixed(1)} fps';

  String _nameOf(ClientScreen screen) =>
      screen.name.isEmpty ? 'Display ${screen.index + 1}' : screen.name;

  Widget _buildDisplayChoice() => Choice(
    icon: context.isWide ? null : Lucide.monitor,
    tooltip: 'Display',
    value: _screen.selected!,
    options: {
      for (final screen in _screen.screens) screen.index: _nameOf(screen),
    },
    onChanged: _screen.select,
    hasArrow: context.isWide,
    hasLabel: context.isWide || !context.hasLargeText,
  );

  /// Phones have an on-screen keyboard, computers a real one.
  Widget _buildKeyboardButton({required bool isRound}) => ListenableBuilder(
    listenable: _captureFocus,
    builder: (context, _) {
      final captures = _captureFocus.hasFocus;
      final isOn = context.isPhone ? _hasKeyboard : captures;
      final tooltip = context.isPhone
          ? 'Keyboard'
          : captures
          ? 'Stop sending keys (right Ctrl)'
          : 'Send my keys';
      void press() {
        if (context.isPhone) {
          setState(() => _hasKeyboard = !_hasKeyboard);
        } else {
          captures ? _captureFocus.unfocus() : _captureFocus.requestFocus();
        }
      }

      // Not focusable: Space and Enter must reach the PC.
      return ExcludeFocus(
        child: isRound
            ? RoundButton(
                icon: Lucide.keyboard,
                tooltip: tooltip,
                isSelected: isOn,
                onPressed: press,
              )
            : IconButton(
                tooltip: tooltip,
                isSelected: isOn,
                icon: const Icon(Lucide.keyboard),
                onPressed: press,
              ),
      );
    },
  );

  List<Widget> _buildBar(BuildContext context) => [
    Expanded(
      child: Row(
        spacing: 8,
        children: [
          if (_screen.screens.length > 1)
            Flexible(flex: 2, child: _buildDisplayChoice()),
          Flexible(
            flex: 2,
            child: Choice(
              tooltip: 'Picture',
              value: AppScope.of(context).settings.screenQuality,
              options: {
                for (final quality in ScreenQuality.values)
                  quality: quality.title,
              },
              onChanged: (quality) => _screen.quality = quality,
            ),
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Tooltip(
                message: _facts,
                child: Text(
                  _speed,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall!.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    if (context.isPhone)
      IconButton(
        tooltip: 'Picture and touch',
        icon: const Icon(Lucide.ellipsis),
        onPressed: _openOptions,
      ),
    _buildKeyboardButton(isRound: false),
    IconButton(
      tooltip: Pages.of(context).isFullScreen
          ? 'Leave full screen'
          : 'Full screen',
      icon: Icon(
        Pages.of(context).isFullScreen ? Lucide.minimize : Lucide.maximize,
      ),
      onPressed: _toggleFullScreen,
    ),
    ExcludeFocus(
      child: Pill(
        icon: Lucide.square,
        label: 'Stop watching',
        color: context.palette.bad,
        onPressed: _screen.stop,
      ),
    ),
  ];

  Widget _buildBottomBar(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Row(
      children: [
        Expanded(
          child: Row(
            spacing: 10,
            children: [
              if (_screen.screens.length > 1)
                Flexible(child: _buildDisplayChoice()),
              Flexible(
                child: Pill(
                  label: AppScope.of(context).settings.screenQuality.title,
                  tooltip: 'Picture and touch',
                  onPressed: _openOptions,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        _buildKeyboardButton(isRound: true),
        const SizedBox(width: 10),
        RoundButton(
          icon: Lucide.square,
          tooltip: 'Stop watching',
          color: context.palette.bad,
          onPressed: _screen.stop,
        ),
      ],
    ),
  );

  /// The tools next to the picture, where height is what is missing.
  Widget _buildRail(BuildContext context) => Material(
    color: context.palette.page,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(4),
      child: Column(
        children: [
          IconButton(
            tooltip: 'Stop watching',
            icon: Icon(Lucide.square, color: context.palette.bad),
            onPressed: _screen.stop,
          ),
          _buildKeyboardButton(isRound: false),
          IconButton(
            tooltip: 'Picture and touch',
            icon: const Icon(Lucide.ellipsis),
            onPressed: _openOptions,
          ),
          if (Pages.of(context).isFullScreen)
            IconButton(
              tooltip: 'Leave full screen',
              icon: const Icon(Lucide.minimize),
              onPressed: _toggleFullScreen,
            ),
        ],
      ),
    ),
  );

  Widget _buildSurface(BuildContext context, AgentInfo agent) {
    final isFullScreen = context.isPhone && Pages.of(context).isFullScreen;
    final isZoomed = _screen.view?.isZoomed ?? false;
    return Stack(
      fit: StackFit.expand,
      children: [
        KeyCapture(
          focusNode: _captureFocus,
          sender: _sender,
          child: ScreenSurface(
            key: _surfaceKey,
            screen: _screen,
            holdsWhileDragging: _holdsWhileDragging,
            onMouseDown: _captureFocus.requestFocus,
          ),
        ),
        if (!context.isWide || isFullScreen) ...[
          if (!isZoomed || !context.hasLargeText)
            Positioned(
              left: 8,
              bottom: 8,
              child: IgnorePointer(child: _OnPicture(child: Text(_speed))),
            ),
          Positioned(
            right: 8,
            bottom: 8,
            child: isZoomed
                ? _WholeScreenButton(onPressed: _screen.showAll)
                : const IgnorePointer(
                    child: _OnPicture(child: Text('Pinch to zoom')),
                  ),
          ),
        ] else if (isZoomed)
          Positioned(
            right: 8,
            bottom: 8,
            child: _WholeScreenButton(onPressed: _screen.showAll),
          ),
        if (isFullScreen)
          const Positioned(
            left: 8,
            top: 8,
            right: 8,
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.topLeft,
                child: _OnPicture(child: ConnectionLine(isCentered: true)),
              ),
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
        // Not in the bar: that would change the size of the picture.
        if (!context.isWide || isFullScreen)
          const Positioned(
            top: 10,
            left: 16,
            right: 16,
            child: Center(child: StopPill()),
          ),
      ],
    );
  }

  String get _facts => [
    _speed,
    '${formatSize(_screen.bytesPerSecond)}/s',
    if (_screen.picture?.image case final image?)
      '${image.width} × ${image.height}',
  ].join(', ');

  static const _gestures = {
    'Tap': 'left click',
    'Tap twice': 'double click',
    'Press long': 'right click',
    'Move one finger': 'as chosen above',
    'Pinch': 'enlarge the picture',
    'Move two fingers':
        'scroll on the PC, or move the picture while it is enlarged',
  };

  Future<void> _openOptions() => showSheet<void>(
    context,
    title: 'Picture and touch',
    builder: (context) => ListenableBuilder(
      listenable: _screen,
      builder: (context, _) => StatefulBuilder(
        builder: (context, rebuild) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Heading('Picture', top: 10),
            Inset(
              child: Segments(
                options: {
                  for (final quality in ScreenQuality.values)
                    quality: quality.title,
                },
                selected: AppScope.of(context).settings.screenQuality,
                onSelected: (quality) => _screen.quality = quality,
              ),
            ),
            Inset(top: 8, child: Text(_facts, style: context.text.bodySmall)),
            const Heading('One finger'),
            Inset(
              child: Segments(
                options: const {true: 'Drags', false: 'Moves the pointer'},
                selected: _holdsWhileDragging,
                onSelected: (holds) {
                  setState(() => _holdsWhileDragging = holds);
                  rebuild(() {});
                },
              ),
            ),
            Inset(
              top: 8,
              child: Text(
                _holdsWhileDragging
                    ? 'Moving a finger drags with the left button held.'
                    : 'Moving a finger moves the pointer without a button.',
                style: context.text.bodySmall,
              ),
            ),
            const Heading('How to use the picture'),
            for (final MapEntry(key: gesture, value: effect)
                in _gestures.entries)
              Inset(
                bottom: 8,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$gesture: ',
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                      TextSpan(text: effect),
                    ],
                  ),
                  style: context.text.bodyMedium,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Small words that stay readable whatever is below them.
class _OnPicture extends StatelessWidget {
  const _OnPicture({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: Palette.picture.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(8),
    ),
    child: DefaultTextStyle(
      style: context.text.labelSmall!.copyWith(
        color: Palette.onPicture,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      child: child,
    ),
  );
}

class _WholeScreenButton extends StatelessWidget {
  const _WholeScreenButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) =>
      Pill(icon: Lucide.zoomOut, label: 'Whole screen', onPressed: onPressed);
}

/// A text over the picture.
class _Overlay extends StatelessWidget {
  const _Overlay(this.text, {this.isBlocking = false});

  final String text;

  /// The picture is an old one and takes no input.
  final bool isBlocking;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Gets smaller rather than hiding the end of the text.
    final card = LayoutBuilder(
      builder: (context, size) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Container(
          margin: const EdgeInsets.all(16),
          padding: const EdgeInsets.fromLTRB(18, 16, 20, 16),
          constraints: BoxConstraints(maxWidth: min(400, size.maxWidth - 32)),
          decoration: BoxDecoration(
            color: isBlocking ? palette.warnFill : palette.card,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: isBlocking
                    ? Icon(Lucide.circleAlert, size: 18, color: palette.warn)
                    : const Busy(),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  text,
                  style: isBlocking
                      ? context.text.bodyMedium!.copyWith(
                          color: palette.warn,
                          fontWeight: FontWeight.w500,
                        )
                      : context.text.bodyMedium,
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
          : IgnorePointer(child: card),
    );
  }
}
