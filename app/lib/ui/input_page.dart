import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'common.dart';
import 'edges.dart';
import 'hid_input.dart';
import 'keyboard_input.dart';
import 'theme.dart';

/// Live keyboard and mouse. Works without the agent.
class InputPage extends StatefulWidget {
  const InputPage({
    super.key,
    required this.isVisible,
    required this.openDevicePage,
  });

  final bool isVisible;
  final VoidCallback openDevicePage;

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
  final _captureFocus = FocusNode(debugLabel: 'keyboard capture');

  // Kept when a rotated phone gets another layout.
  final _padKey = GlobalKey();
  final _keyboardKey = GlobalKey();

  @override
  void didUpdateWidget(InputPage old) {
    super.didUpdateWidget(old);
    if (!widget.isVisible && _captureFocus.hasFocus) _captureFocus.unfocus();
  }

  @override
  void dispose() {
    _captureFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.phase != LinkPhase.connected) {
      return NoAgent(openDevicePage: widget.openDevicePage);
    }
    final keyboard = _keyboard(context, state);
    final pad = _MousePad(key: _padKey, sender: _sender);
    return PageFrame(
      child: Builder(
        builder: (context) => SingleChildScrollView(
          padding: context.edges(vertical: Space.s),
          child: context.isWide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: keyboard),
                    const SizedBox(width: Space.xl),
                    Expanded(child: pad),
                  ],
                )
              : Column(children: [pad, keyboard]),
        ),
      ),
    );
  }

  Widget _keyboard(BuildContext context, AppState state) {
    final layout = switch (state.status?.layout) {
      'de' => 'German',
      'us' => 'US',
      _ => 'unknown',
    };
    return Column(
      key: _keyboardKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Section(
          title: 'Keyboard',
          child: Panel(
            child: KeyboardInput(
              sender: _sender,
              note: 'Typed for a $layout keyboard layout on the client.',
            ),
          ),
        ),
        _Capture(focusNode: _captureFocus, sender: _sender),
        if (state.isSimulated) const _SimulatorLog(),
      ],
    );
  }
}

/// Sends the keys of a physical keyboard, switched on by hand.
class _Capture extends StatelessWidget {
  const _Capture({required this.focusNode, required this.sender});

  final FocusNode focusNode;
  final HidSender sender;

  @override
  Widget build(BuildContext context) => Section(
    title: context.isPhone ? 'Attached keyboard' : 'This keyboard',
    child: Panel(
      child: KeyCapture(
        focusNode: focusNode,
        sender: sender,
        child: Builder(
          builder: (context) {
            final active = Focus.of(context).hasFocus;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.isPhone
                      ? active
                            ? 'Every key of the keyboard attached to this phone '
                                  'goes to the client. Press the right Ctrl key '
                                  'or the button to stop.'
                            : 'Send the keys of a keyboard attached to this '
                                  'phone to the client as you press them.'
                      : active
                      ? 'Every key goes to the client. Press the right Ctrl key '
                            'to stop. Shortcuts of this desktop still work here '
                            'and not there.'
                      : 'Send the keys of the keyboard on this computer to the '
                            'client as you press them.',
                ),
                const SizedBox(height: Space.m),
                // Not focusable: Space and Enter must reach the client.
                ExcludeFocus(
                  child: active
                      ? FilledButton(
                          onPressed: focusNode.unfocus,
                          child: const Text('Stop sending keys'),
                        )
                      : OutlinedButton(
                          onPressed: focusNode.requestFocus,
                          child: const Text('Send my keys'),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// Works like a touchpad: movement is relative, a tap is a left click.
class _MousePad extends StatefulWidget {
  const _MousePad({super.key, required this.sender});

  final HidSender sender;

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
  Widget build(BuildContext context) => Section(
    title: 'Mouse',
    child: Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.colors.surfaceContainer,
        borderRadius: const BorderRadius.all(Corner.panel),
      ),
      // The line is part of the pad and stays above its buttons.
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: context.colors.outlineVariant),
        borderRadius: const BorderRadius.all(Corner.panel),
      ),
      child: Column(
        children: [
          Listener(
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
                    GestureRecognizerFactoryWithHandlers<
                      EagerGestureRecognizer
                    >(EagerGestureRecognizer.new, (_) {}),
              },
              child: _PadSurface(
                onMove: _move,
                onScroll: (pixels) => _scroll(pixels, 24),
                onTap: () => _click(_left),
                onSecondaryTap: () => _click(_right),
              ),
            ),
          ),
          const Divider(),
          IntrinsicHeight(
            child: Row(
              children: [
                Expanded(child: _button(context, 'Left button', _left)),
                const VerticalDivider(),
                Expanded(child: _button(context, 'Right button', _right)),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _button(BuildContext context, String label, int button) {
    final isDown = _buttons & button != 0;
    return Listener(
      onPointerDown: (_) {
        context.tick();
        _hold(button, down: true);
      },
      onPointerUp: (_) => _hold(button, down: false),
      onPointerCancel: (_) => _hold(button, down: false),
      child: TextButton(
        onPressed: () {},
        style: TextButton.styleFrom(
          minimumSize: const Size.fromHeight(60),
          shape: const RoundedRectangleBorder(),
          foregroundColor: isDown
              ? context.colors.onPrimary
              : context.colors.onSurface,
          backgroundColor: isDown ? context.colors.primary : null,
        ),
        child: FitText(label),
      ),
    );
  }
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
      constraints: const BoxConstraints(minHeight: 260),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(Space.xl),
      child: Text(
        'Drag to move the pointer, tap to click. Two fingers scroll, a tap '
        'with two fingers is a right click.',
        textAlign: TextAlign.center,
        style: context.text.bodySmall,
      ),
    ),
  );
}

class _SimulatorLog extends StatelessWidget {
  const _SimulatorLog();

  @override
  Widget build(BuildContext context) {
    final log = AppScope.of(context).simulatorLog;
    return Section(
      title: 'What the simulated device received',
      child: Panel(
        child: SelectableText(
          log.isEmpty ? 'Nothing yet' : log.reversed.take(12).join('\n'),
          style: monospace.copyWith(color: context.colors.onSurface),
        ),
      ),
    );
  }
}
