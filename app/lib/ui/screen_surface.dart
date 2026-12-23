import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screen/pointer_sender.dart';
import '../screen/remote_screen.dart';
import 'theme.dart';

enum _Touch {
  none,

  /// One finger is down and can still become anything.
  waiting,
  dragging,

  /// Two fingers are down; their first movement decides.
  two,
  zooming,
  scrolling,

  /// Whatever it was is over. The fingers have to be lifted first.
  done,
}

/// The client's screen. A mouse acts on it directly, fingers through gestures.
class ScreenSurface extends StatefulWidget {
  const ScreenSurface({
    super.key,
    required this.screen,
    required this.holdsWhileDragging,
    required this.onMouseDown,
  });

  final RemoteScreen screen;

  /// Whether a finger that moves holds the left button.
  final bool holdsWhileDragging;
  final VoidCallback onMouseDown;

  @override
  State<ScreenSurface> createState() => _ScreenSurfaceState();
}

class _ScreenSurfaceState extends State<ScreenSurface> {
  static const _anyButton =
      PointerSender.left | PointerSender.right | PointerSender.middle;
  static const _moveDistance = 12.0;
  static const _scrollDistance = 24.0;
  static const _wheelDistance = 50.0;

  /// The mouse was pressed next to the screen, so its buttons do not count.
  bool _isOutside = false;
  final _fingers = <int, Offset>{};
  var _touch = _Touch.none;
  Offset _start = Offset.zero;
  Timer? _longPress;

  /// The previous tap, for a double tap that does not hit the same pixel.
  Offset _lastTap = Offset.infinite;
  Duration _lastTapTime = Duration.zero;

  /// The two fingers when they were looked at last.
  var _last = (middle: Offset.zero, span: 0.0);
  double _scrollRest = 0;

  RemoteScreen get _screen => widget.screen;
  int get _dragButtons => widget.holdsWhileDragging ? PointerSender.left : 0;

  @override
  void dispose() {
    _longPress?.cancel();
    super.dispose();
  }

  bool _isOnScreen(Offset position) =>
      _screen.view?.contains(position) ?? false;

  void _click(Offset position, int button) => _screen
    ..point(position, button)
    ..point(position, 0);

  void _mouse(PointerEvent event) => _screen.point(
    event.localPosition,
    _isOutside ? 0 : event.buttons & _anyButton,
  );

  void _scroll(Offset position, double steps, {int buttons = 0}) {
    _scrollRest += steps;
    final whole = _scrollRest.truncate();
    if (whole == 0) return;
    _scrollRest -= whole;
    _screen.point(position, buttons, wheel: whole);
  }

  void _down(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse) {
      widget.onMouseDown();
      _isOutside = !_isOnScreen(event.localPosition);
      _mouse(event);
      return;
    }
    _fingers[event.pointer] = event.localPosition;
    _longPress?.cancel();
    switch (_fingers.length) {
      case 1:
        _touch = _Touch.waiting;
        _start = event.localPosition;
        _longPress = Timer(kLongPressTimeout, () {
          _touch = _Touch.done;
          if (!_isOnScreen(_start)) return;
          HapticFeedback.mediumImpact();
          _click(_start, PointerSender.right);
        });
      case 2:
        _screen.pointer.release();
        _touch = _touch == _Touch.done ? _Touch.done : _Touch.two;
        _scrollRest = 0;
        _last = _pair();
      default:
        _touch = _Touch.done;
    }
  }

  ({Offset middle, double span}) _pair() {
    final [first, second, ...] = _fingers.values.toList();
    return (middle: (first + second) / 2, span: (first - second).distance);
  }

  void _move(PointerMoveEvent event) {
    if (event.kind == PointerDeviceKind.mouse) return _mouse(event);
    if (!_fingers.containsKey(event.pointer)) return;
    final position = _fingers[event.pointer] = event.localPosition;
    switch (_touch) {
      case _Touch.waiting:
        if ((position - _start).distance < _moveDistance) return;
        _longPress?.cancel();
        if (!_isOnScreen(_start)) {
          _touch = _Touch.done;
          return;
        }
        _touch = _Touch.dragging;
        _screen
          ..point(_start, _dragButtons)
          ..point(position, _dragButtons);
      case _Touch.dragging:
        _screen.point(position, _dragButtons);
      case _Touch.two:
        final pair = _pair();
        final spread = (pair.span - _last.span).abs();
        final travelled = (pair.middle - _last.middle).distance;
        if (spread < _moveDistance && travelled < _moveDistance) return;
        _touch = (_screen.view?.isZoomed ?? false) || spread > travelled
            ? _Touch.zooming
            : _Touch.scrolling;
        _last = pair;
      case _Touch.zooming:
        final pair = _pair();
        _screen.move(
          _last.middle,
          pair.middle,
          factor: _last.span > 0 && pair.span > 0 ? pair.span / _last.span : 1,
        );
        _last = pair;
      case _Touch.scrolling:
        final pair = _pair();
        // The content follows the fingers.
        _scroll(
          _last.middle,
          (pair.middle.dy - _last.middle.dy) / _scrollDistance,
        );
        _last = pair;
      case _Touch.none || _Touch.done:
    }
  }

  void _up(PointerEvent event) {
    if (event.kind == PointerDeviceKind.mouse) {
      event is PointerCancelEvent
          ? _screen.pointer.release()
          : _screen.point(event.localPosition, 0);
      return;
    }
    if (_fingers.remove(event.pointer) == null) return;
    _longPress?.cancel();
    if (event is PointerCancelEvent) {
      _screen.pointer.release();
    } else if (_touch == _Touch.waiting) {
      _tap(event.localPosition, event.timeStamp);
    } else if (_touch == _Touch.dragging) {
      _screen.point(event.localPosition, 0);
    }
    _touch = _fingers.isEmpty ? _Touch.none : _Touch.done;
  }

  void _tap(Offset position, Duration time) {
    if (!_isOnScreen(position)) return;
    final isSecond =
        time - _lastTapTime < kDoubleTapTimeout &&
        (position - _lastTap).distance < kDoubleTapSlop / 2;
    _lastTap = isSecond ? _lastTap : position;
    _lastTapTime = time;
    _click(_lastTap, PointerSender.left);
  }

  void _signal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_isOnScreen(event.localPosition)) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => _scroll(
        event.localPosition,
        -event.scrollDelta.dy / _wheelDistance,
        buttons: event.buttons & _anyButton,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      _screen.resize(size.biggest, MediaQuery.devicePixelRatioOf(context));
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        onPointerHover: _mouse,
        onPointerSignal: _signal,
        // Two fingers on a touchpad.
        onPointerPanZoomUpdate: (event) =>
            _scroll(event.localPosition, event.panDelta.dy / _scrollDistance),
        child: ClipRect(
          child: CustomPaint(
            size: Size.infinite,
            painter: _ScreenPainter(_screen, context.states.picture),
          ),
        ),
      );
    },
  );
}

class _ScreenPainter extends CustomPainter {
  _ScreenPainter(this.screen, this.background) : super(repaint: screen.repaint);

  final RemoteScreen screen;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final view = screen.view;
    final picture = screen.picture;
    if (view == null || picture == null) return;
    final overview = screen.overview;
    if (overview != null && !identical(overview, picture)) {
      // Older than the picture, so it is darker.
      _draw(canvas, overview, view.toView(overview.area.rect), 0.4);
    }
    _draw(canvas, picture, view.toView(picture.area.rect), 1);
    if (screen.clientPointer case final position?) {
      _drawPointer(canvas, position * view.scale + view.origin);
    }
  }

  static void _draw(
    Canvas canvas,
    ShownPicture picture,
    Rect target,
    double opacity,
  ) {
    final image = picture.image;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      target,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, opacity),
    );
  }

  static final _arrow = Path()
    ..lineTo(0, 16)
    ..lineTo(3.8, 12.4)
    ..lineTo(6.4, 18.2)
    ..lineTo(8.9, 17.1)
    ..lineTo(6.3, 11.4)
    ..lineTo(11.4, 11.2)
    ..close();

  static void _drawPointer(Canvas canvas, Offset tip) {
    final arrow = _arrow.shift(tip);
    canvas
      ..drawPath(arrow, Paint()..color = Colors.white)
      ..drawPath(
        arrow,
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..strokeJoin = StrokeJoin.round,
      );
  }

  @override
  bool shouldRepaint(_ScreenPainter old) =>
      old.screen != screen || old.background != background;
}
