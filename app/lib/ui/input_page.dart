import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'frame.dart';
import 'hid_input.dart';
import 'icons.dart';
import 'keyboard_input.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// Live keyboard and mouse. Works without the agent.
class InputPage extends StatefulWidget {
  const InputPage({super.key, required this.isVisible});

  final bool isVisible;

  @override
  State<InputPage> createState() => _InputPageState();
}

class _InputPageState extends State<InputPage> {
  late final _sender = HidSender(
    AppScope.read(context).backend,
    onProblem: (message) {
      if (mounted) showMessage(context, message);
    },
  );
  late final KeyboardModel _keyboard;
  final _captureFocus = FocusNode(debugLabel: 'keyboard capture');

  // Kept when a rotated phone gets another layout.
  final _padKey = GlobalKey();

  /// The height of everything below the pad: buttons, two rows of keys and what
  /// is between them.
  static const _keysHeight = 188.0;
  static const _smallestPad = 150.0;

  @override
  void initState() {
    super.initState();
    _keyboard = KeyboardModel(_sender);
  }

  @override
  void didUpdateWidget(InputPage old) {
    super.didUpdateWidget(old);
    if (!widget.isVisible && _captureFocus.hasFocus) _captureFocus.unfocus();
  }

  @override
  void dispose() {
    _captureFocus.dispose();
    _keyboard.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.phase != LinkPhase.connected) {
      return const NoAgent(page: AppPage.input);
    }
    return PageFrame(
      page: AppPage.input,
      action: RoundButton(
        icon: Lucide.ellipsis,
        tooltip: 'More keys and help',
        onPressed: () => _openMore(state),
      ),
      bottom: context.isWide
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TypeLine(model: _keyboard),
            ),
      child: KeyCapture(
        focusNode: _captureFocus,
        sender: _sender,
        child: context.isWide
            ? _buildWide(context, state)
            : LayoutBuilder(builder: _buildNarrow),
      ),
    );
  }

  Widget _buildNarrow(BuildContext context, BoxConstraints size) {
    final padding =
        context.edges(vertical: 0) + const EdgeInsets.fromLTRB(16, 12, 16, 16);
    final height = size.maxHeight - padding.vertical;
    final pad = _MousePad(
      key: _padKey,
      sender: _sender,
      captureFocus: _captureFocus,
    );
    final keys = MainKeys(model: _keyboard);
    if (height < _keysHeight + _smallestPad && size.maxWidth >= 560) {
      return SingleChildScrollView(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SizedBox(height: max(_smallestPad, height), child: pad),
            ),
            const SizedBox(width: 14),
            Expanded(child: keys),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      physics: onlyWhenLonger,
      padding: padding,
      child: Column(
        children: [
          SizedBox(
            height:
                max(_smallestPad, height - _keysHeight) +
                _MousePad.buttonsHeight,
            child: pad,
          ),
          const SizedBox(height: 22),
          keys,
        ],
      ),
    );
  }

  Widget _buildWide(BuildContext context, AppState state) => Builder(
    builder: (context) => LayoutBuilder(
      builder: (context, size) {
        final keyboard = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TypeLine(model: _keyboard),
            const SizedBox(height: 10),
            Text(_layoutNote(state), style: context.text.bodySmall),
            const SizedBox(height: 22),
            AllKeys(model: _keyboard),
            const SizedBox(height: 28),
            _Capture(focusNode: _captureFocus),
            if (state.isSimulated) ...[
              const SizedBox(height: 28),
              const _SimulatorLog(),
            ],
          ],
        );
        final pad = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 340,
              child: _MousePad(
                key: _padKey,
                sender: _sender,
                captureFocus: _captureFocus,
              ),
            ),
            const SizedBox(height: 10),
            Text(_padHelp, style: context.text.bodySmall),
          ],
        );
        return SingleChildScrollView(
          padding:
              context.edges(vertical: 24) +
              EdgeInsets.symmetric(horizontal: context.gutter),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: size.maxWidth < 760
                  ? Column(
                      children: [pad, const SizedBox(height: 28), keyboard],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: keyboard),
                        const SizedBox(width: 32),
                        Expanded(child: pad),
                      ],
                    ),
            ),
          ),
        );
      },
    ),
  );

  static const _padHelp =
      'Drag to move the pointer, tap to click. Two fingers scroll, a tap with '
      'two fingers is a right click.';

  static String _layoutNote(AppState state) {
    final layout = switch (state.status?.layout) {
      'de' => 'German',
      'us' => 'US',
      _ => 'unknown',
    };
    return 'Typed for a $layout keyboard layout on the PC.';
  }

  /// On phones. A computer has the room to show it all.
  Future<void> _openMore(AppState state) async {
    final captures = await showSheet<bool>(
      context,
      title: 'Keys',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Inset(top: 8, child: AllKeys(model: _keyboard)),
          Inset(
            top: 18,
            child: Text(_layoutNote(state), style: context.text.bodySmall),
          ),
          const Heading('Touchpad'),
          Inset(child: Text(_padHelp, style: context.text.bodyMedium)),
          Heading(context.isPhone ? 'Attached keyboard' : 'This keyboard'),
          Inset(
            child: Text(
              'Send the keys of ${_keyboardOf(context)} to the PC as you '
              'press them.',
              style: context.text.bodyMedium,
            ),
          ),
          Inset(
            top: 14,
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const FitText('Send my keys'),
            ),
          ),
          if (state.isSimulated) const Inset(top: 24, child: _SimulatorLog()),
        ],
      ),
    );
    if (captures ?? false) _captureFocus.requestFocus();
  }
}

String _keyboardOf(BuildContext context) => context.isPhone
    ? 'a keyboard attached to this phone'
    : 'the keyboard on this computer';

String _activeCapture(BuildContext context) => context.isPhone
    ? 'Every key of the keyboard attached to this phone goes to the PC. Press '
          'the right Ctrl key or the button to stop.'
    : 'Every key goes to the PC. Press the right Ctrl key to stop. Shortcuts '
          'of this desktop still work here and not there.';

/// Switches the keys of a physical keyboard on and off.
class _Capture extends StatelessWidget {
  const _Capture({required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: focusNode,
    builder: (context, _) {
      final isActive = focusNode.hasPrimaryFocus;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isActive
                ? _activeCapture(context)
                : 'Send the keys of ${_keyboardOf(context)} to the PC as you '
                      'press them.',
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 12),
          // Not focusable: Space and Enter must reach the PC.
          ExcludeFocus(
            child: Pill(
              label: isActive ? 'Stop sending keys' : 'Send my keys',
              isMain: isActive,
              onPressed: isActive ? focusNode.unfocus : focusNode.requestFocus,
            ),
          ),
        ],
      );
    },
  );
}

/// Works like a touchpad: movement is relative, a tap is a left click.
class _MousePad extends StatefulWidget {
  const _MousePad({
    super.key,
    required this.sender,
    required this.captureFocus,
  });

  static const buttonsHeight = 58.0;

  final HidSender sender;

  /// Shown here while it is on, because it is switched on in a sheet.
  final FocusNode captureFocus;

  @override
  State<_MousePad> createState() => _MousePadState();
}

class _MousePadState extends State<_MousePad> {
  static const _left = 1;
  static const _right = 2;

  /// Buttons held on the client.
  int _buttons = 0;
  Offset _rest = Offset.zero;
  double _scrollRest = 0;

  void _report({int dx = 0, int dy = 0, int wheel = 0}) => widget.sender.send({
    'mouse': {'dx': dx, 'dy': dy, 'wheel': wheel, 'buttons': _buttons},
  });

  void _move(Offset delta) {
    _rest += delta * 1.5;
    final dx = _rest.dx.truncate();
    final dy = _rest.dy.truncate();
    if (dx == 0 && dy == 0) return;
    _rest -= Offset(dx.toDouble(), dy.toDouble());
    _report(dx: dx, dy: dy);
  }

  void _scroll(double pixels, double perStep) {
    _scrollRest -= pixels / perStep;
    final steps = _scrollRest.truncate();
    if (steps == 0) return;
    _scrollRest -= steps;
    _report(wheel: steps.clamp(-127, 127));
  }

  void _hold(int button, {required bool down}) {
    setState(() => _buttons = down ? _buttons | button : _buttons & ~button);
    _report();
  }

  void _click(int button) {
    _hold(button, down: true);
    _hold(button, down: false);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              GestureBinding.instance.pointerSignalResolver.register(
                event,
                (_) => _scroll(event.scrollDelta.dy, 50),
              );
            }
          },
          child: RawGestureDetector(
            gestures: {
              // Wins against the page's own scrolling.
              EagerGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                    EagerGestureRecognizer.new,
                    (_) {},
                  ),
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                _PadSurface(
                  onMove: _move,
                  onScroll: (pixels) => _scroll(pixels, 24),
                  onTap: () => _click(_left),
                  onSecondaryTap: () => _click(_right),
                ),
                if (!context.isWide) _CaptureNotice(widget.captureFocus),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Row(
        spacing: 8,
        children: [
          for (final (label, button) in const [
            ('Left', _left),
            ('Right', _right),
          ])
            Expanded(
              child: _PadButton(
                label: label,
                isDown: _buttons & button != 0,
                onHold: (down) => _hold(button, down: down),
                onClick: () => _click(button),
              ),
            ),
        ],
      ),
    ],
  );
}

/// Every key goes to the PC, which the operator has to know.
class _CaptureNotice extends StatelessWidget {
  const _CaptureNotice(this.focusNode);

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: focusNode,
    builder: (context, _) => focusNode.hasPrimaryFocus
        ? Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  Text(
                    _activeCapture(context),
                    textAlign: TextAlign.center,
                    style: context.text.bodyMedium,
                  ),
                  const SizedBox(height: 10),
                  ExcludeFocus(
                    child: Pill(
                      label: 'Stop sending keys',
                      isMain: true,
                      onPressed: focusNode.unfocus,
                    ),
                  ),
                ],
              ),
            ),
          )
        : const SizedBox.shrink(),
  );
}

/// A mouse button, held as long as the finger is on it.
class _PadButton extends StatelessWidget {
  const _PadButton({
    required this.label,
    required this.isDown,
    required this.onHold,
    required this.onClick,
  });

  final String label;
  final bool isDown;
  final ValueChanged<bool> onHold;
  final VoidCallback onClick;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '$label button',
    onTap: onClick,
    excludeSemantics: true,
    child: Listener(
      onPointerDown: (_) {
        context.tick();
        onHold(true);
      },
      onPointerUp: (_) => onHold(false),
      onPointerCancel: (_) => onHold(false),
      child: Container(
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isDown ? context.palette.main : context.palette.card,
          borderRadius: BorderRadius.circular(context.isTouch ? 13 : 10),
          border: Border.all(
            color: isDown ? context.palette.main : context.palette.line,
          ),
        ),
        child: FitText(
          label,
          style: context.text.bodyMedium!.copyWith(
            fontWeight: FontWeight.w500,
            color: isDown ? context.palette.onMain : context.palette.ink,
          ),
        ),
      ),
    ),
  );
}

class _PadSurface extends StatefulWidget {
  const _PadSurface({
    required this.onMove,
    required this.onScroll,
    required this.onTap,
    required this.onSecondaryTap,
  });

  final ValueChanged<Offset> onMove;
  final ValueChanged<double> onScroll;
  final VoidCallback onTap;
  final VoidCallback onSecondaryTap;

  @override
  State<_PadSurface> createState() => _PadSurfaceState();
}

class _PadSurfaceState extends State<_PadSurface> {
  static const _tapTime = Duration(milliseconds: 250);
  static const _tapDistance = 6.0;

  final _pointers = <int>{};
  int _mostPointers = 0;
  double _travelled = 0;
  Duration _start = Duration.zero;
  bool _secondary = false;

  void _down(PointerDownEvent event) {
    if (_pointers.isEmpty) {
      _start = event.timeStamp;
      _travelled = 0;
      _mostPointers = 0;
      _secondary = event.buttons == kSecondaryButton;
    }
    _pointers.add(event.pointer);
    if (_pointers.length > _mostPointers) _mostPointers = _pointers.length;
  }

  void _move(PointerMoveEvent event) {
    _travelled += event.delta.distance;
    if (_pointers.length == 1) {
      if (_travelled > _tapDistance) widget.onMove(event.delta);
    } else {
      // Every finger reports its own movement.
      widget.onScroll(event.delta.dy / _pointers.length);
    }
  }

  void _up(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.isNotEmpty ||
        event is PointerCancelEvent ||
        _travelled > _tapDistance ||
        event.timeStamp - _start > _tapTime) {
      return;
    }
    if (_mostPointers == 2 || _secondary) {
      widget.onSecondaryTap();
    } else {
      widget.onTap();
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.palette.fill,
        borderRadius: BorderRadius.circular(context.isTouch ? 26 : 18),
        border: context.palette.outline,
      ),
      child: Text(
        'Touchpad',
        style: context.text.bodyMedium!.copyWith(color: context.palette.faint),
      ),
    ),
  );
}

class _SimulatorLog extends StatelessWidget {
  const _SimulatorLog();

  @override
  Widget build(BuildContext context) {
    final log = AppScope.of(context).simulatorLog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'What the simulated device received',
          style: context.text.bodySmall,
        ),
        const SizedBox(height: 6),
        SelectableText(
          log.isEmpty ? 'Nothing yet' : log.reversed.take(12).join('\n'),
          style: monospace.copyWith(fontSize: 12.5, color: context.palette.ink),
        ),
      ],
    );
  }
}
