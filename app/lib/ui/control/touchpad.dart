import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'hid_input.dart';

const _left = 1;
const _right = 2;

class Touchpad extends StatefulWidget {
  const Touchpad({super.key, required this.sender, this.notice});

  static const buttonsHeight = 54.0;

  final HidSender sender;

  final Widget? notice;

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> {
  static const _clickTime = Duration(milliseconds: 40);
  static const _speed = 1.5;
  static const _pixelsPerStep = 24.0;

  int _buttons = 0;
  Offset _rest = Offset.zero;
  double _scrollRest = 0;
  Timer? _clickEnd;

  @override
  void dispose() {
    _clickEnd?.cancel();
    if (_buttons != 0) {
      _buttons = 0;
      _report();
    }
    super.dispose();
  }

  void _report({int dx = 0, int dy = 0, int wheel = 0}) => widget.sender.send({
    'mouse': {'dx': dx, 'dy': dy, 'wheel': wheel, 'buttons': _buttons},
  });

  void _move(Offset delta) {
    _endClick();
    _rest += delta * _speed;
    final dx = _rest.dx.truncate();
    final dy = _rest.dy.truncate();
    if (dx == 0 && dy == 0) return;
    _rest -= Offset(dx.toDouble(), dy.toDouble());
    _report(dx: dx, dy: dy);
  }

  void _scroll(double steps) {
    _scrollRest += steps;
    final whole = _scrollRest.truncate();
    if (whole == 0) return;
    _scrollRest -= whole;
    _report(wheel: whole.clamp(-127, 127));
  }

  void _hold(int button, {required bool down}) {
    _endClick();
    final buttons = down ? _buttons | button : _buttons & ~button;
    if (buttons == _buttons) return;
    setState(() => _buttons = buttons);
    _report();
  }

  void _click(int button) {
    context.tick();
    _hold(button, down: true);
    _clickEnd = Timer(_clickTime, _endClick);
  }

  void _endClick() {
    if (_clickEnd == null) return;
    _clickEnd!.cancel();
    _clickEnd = null;
    setState(() => _buttons = 0);
    _report();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final radius = BorderRadius.circular(context.isTouch ? 26 : 18);
    return Container(
      decoration: BoxDecoration(color: palette.fill, borderRadius: radius),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: _Unscrolled(
              onWheel: (pixels) => _scroll(-pixels / 50),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _Surface(
                          onMove: _move,
                          onScroll: (pixels) =>
                              _scroll(-pixels / _pixelsPerStep),
                          onClick: () => _click(_left),
                          onSecondaryClick: () => _click(_right),
                          onHold: (down) {
                            if (down) context.tick();
                            _hold(_left, down: down);
                          },
                          hasHelp: widget.notice == null,
                        ),
                        ?widget.notice,
                      ],
                    ),
                  ),
                  VerticalDivider(width: 1, color: palette.line),
                  _ScrollStrip(onScroll: _scroll),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: palette.line),
          SizedBox(
            height: Touchpad.buttonsHeight,
            child: Row(
              children: [
                _buildButton('Left click', _left),
                VerticalDivider(width: 1, color: palette.line),
                _buildButton('Right click', _right),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildButton(String label, int button) => Expanded(
    child: _PadButton(
      label: label,
      isDown: _buttons & button != 0,
      onHold: (down) => _hold(button, down: down),
      onClick: () => _click(button),
    ),
  );
}

class _Unscrolled extends StatelessWidget {
  const _Unscrolled({required this.onWheel, required this.child});

  final ValueChanged<double> onWheel;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
      if (event is PointerScrollEvent) {
        GestureBinding.instance.pointerSignalResolver.register(
          event,
          (_) => onWheel(event.scrollDelta.dy),
        );
      }
    },
    child: RawGestureDetector(
      gestures: {
        EagerGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
              EagerGestureRecognizer.new,
              (_) {},
            ),
      },
      child: child,
    ),
  );
}

class _Surface extends StatefulWidget {
  const _Surface({
    required this.onMove,
    required this.onScroll,
    required this.onClick,
    required this.onSecondaryClick,
    required this.onHold,
    required this.hasHelp,
  });

  final ValueChanged<Offset> onMove;
  final ValueChanged<double> onScroll;
  final VoidCallback onClick;
  final VoidCallback onSecondaryClick;
  final ValueChanged<bool> onHold;
  final bool hasHelp;

  @override
  State<_Surface> createState() => _SurfaceState();
}

class _SurfaceState extends State<_Surface> {
  static const _holdTime = Duration(milliseconds: 500);
  static const _settleTime = Duration(milliseconds: 180);
  static const _wobble = 18.0;
  static const _slowWobble = 6.0;
  static const _spotSize = 56.0;

  final _starts = <int, Offset>{};
  int _mostFingers = 0;
  Duration _began = Duration.zero;
  Offset _waiting = Offset.zero;
  bool _isSecondary = false;
  bool _hasMoved = false;
  bool _isHolding = false;
  Offset _spot = Offset.zero;
  Timer? _holdTimer;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  void _down(PointerDownEvent event) {
    if (_starts.isEmpty) {
      _began = event.timeStamp;
      _waiting = Offset.zero;
      _mostFingers = 0;
      _hasMoved = false;
      _isSecondary = event.buttons == kSecondaryButton;
      if (!_isSecondary) _holdTimer = Timer(_holdTime, _startHold);
    } else {
      _holdTimer?.cancel();
    }
    _starts[event.pointer] = event.localPosition;
    _mostFingers = max(_mostFingers, _starts.length);
    setState(() => _spot = event.localPosition);
  }

  void _startHold() {
    setState(() => _isHolding = true);
    widget.onHold(true);
  }

  void _move(PointerMoveEvent event) {
    final start = _starts[event.pointer];
    if (start == null) return;
    if (_mostFingers > 1 && !_isHolding) {
      if ((event.localPosition - start).distance > _wobble) _hasMoved = true;
      if (_hasMoved && _starts.length > 1) {
        widget.onScroll(event.delta.dy / _starts.length);
      }
      return;
    }
    setState(() => _spot = event.localPosition);
    if (_hasMoved || _isHolding) {
      widget.onMove(event.delta);
      return;
    }
    _waiting += event.delta;
    final isSettled = event.timeStamp - _began > _settleTime;
    if (_waiting.distance <= (isSettled ? _slowWobble : _wobble)) return;
    _hasMoved = true;
    _holdTimer?.cancel();
    widget.onMove(_waiting);
  }

  void _up(PointerEvent event) {
    if (_starts.remove(event.pointer) == null || _starts.isNotEmpty) return;
    _holdTimer?.cancel();
    final wasHolding = _isHolding;
    setState(() => _isHolding = false);
    if (wasHolding) {
      widget.onHold(false);
    } else if (!_hasMoved && event is! PointerCancelEvent) {
      _mostFingers > 1 || _isSecondary
          ? widget.onSecondaryClick()
          : widget.onClick();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouched = _starts.isNotEmpty;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: Stack(
        children: [
          if (widget.hasHelp)
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: isTouched ? 0 : 1,
                duration: context.motion(Motion.fast),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        context.isTouch
                            ? 'Tap to click\n'
                                  'Hold, then move to drag\n'
                                  'Two fingers scroll or right-click'
                            : 'Press and move for the pointer\n'
                                  'Hold, then move to drag\n'
                                  'Click, right-click and scroll',
                        textAlign: TextAlign.center,
                        style: context.text.bodyMedium!.copyWith(
                          color: palette.faint,
                          height: 1.6,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: _spot.dx - _spotSize / 2,
            top: _spot.dy - _spotSize / 2,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: isTouched ? 1 : 0,
                duration: context.motion(Motion.fast),
                child: AnimatedScale(
                  scale: _isHolding ? 1.3 : 1,
                  duration: context.motion(Motion.fast),
                  child: Container(
                    width: _spotSize,
                    height: _spotSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.ink.withValues(
                        alpha: _isHolding ? 0.32 : 0.14,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScrollStrip extends StatefulWidget {
  const _ScrollStrip({required this.onScroll});

  final ValueChanged<double> onScroll;

  @override
  State<_ScrollStrip> createState() => _ScrollStripState();
}

class _ScrollStripState extends State<_ScrollStrip> {
  static const _pixelsPerStep = 16.0;
  static const _tapSteps = 3.0;

  double _travelled = 0;
  bool _isTouched = false;

  void _touch(bool isTouched) => setState(() => _isTouched = isTouched);

  @override
  Widget build(BuildContext context) {
    final color = _isTouched ? context.palette.ink : context.palette.faint;
    return Semantics(
      label: 'Scroll',
      onIncrease: () => widget.onScroll(_tapSteps),
      onDecrease: () => widget.onScroll(-_tapSteps),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) {
          _travelled = 0;
          _touch(true);
        },
        onPointerMove: (event) {
          _travelled += event.delta.dy;
          widget.onScroll(-event.delta.dy / _pixelsPerStep);
        },
        onPointerCancel: (_) => _touch(false),
        onPointerUp: (event) {
          _touch(false);
          if (_travelled.abs() >= _pixelsPerStep / 2) return;
          context.tick();
          final isUpper = event.localPosition.dy < context.size!.height / 2;
          widget.onScroll(isUpper ? _tapSteps : -_tapSteps);
        },
        child: SizedBox(
          width: touchTarget,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Icon(Lucide.arrowUp, size: 18, color: color),
              Icon(Lucide.arrowDown, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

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
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      label: label,
      onTap: onClick,
      excludeSemantics: true,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) {
          context.tick();
          onHold(true);
        },
        onPointerUp: (_) => onHold(false),
        onPointerCancel: (_) => onHold(false),
        child: AnimatedContainer(
          duration: isDown ? Duration.zero : context.motion(Motion.medium),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          color: isDown ? palette.main : palette.card,
          child: FitText(
            label,
            style: context.text.bodyMedium!.copyWith(
              fontWeight: FontWeight.w500,
              color: isDown ? palette.onMain : palette.ink,
            ),
          ),
        ),
      ),
    );
  }
}
