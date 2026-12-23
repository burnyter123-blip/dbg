import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../platform/app_window.dart';
import 'scope.dart';
import 'theme.dart';

const _button = 34.0;
const _gap = 2.0;
const _controlsWidth = 3 * _button + 2 * _gap;

/// The bar of a page, which has the buttons of the window at its end.
const _wideBar = 56.0;

/// Above the bar of a page in a narrow window, as on a phone.
const _narrowBar = 40.0;

/// Same radius as in `linux/runner/window_frame.cc`.
const _corners = BorderRadius.all(Radius.circular(12));

extension WindowRoom on BuildContext {
  bool get hasOwnFrame => AppScope.read(this).platform.window != null;

  /// What the bar at the top right leaves free for the buttons of the window.
  double get windowControlsRoom => hasOwnFrame ? _controlsWidth : 0;
}

/// Everything a title bar does, without one: the buttons are above the app, and
/// the empty parts of the bars at the top move the window.
class WindowFrame extends StatelessWidget {
  const WindowFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final window = AppScope.read(context).platform.window;
    if (window == null) return child;
    final isWide = context.isWide;
    final height = isWide ? _wideBar : _narrowBar;
    final media = MediaQuery.of(context);
    return ValueListenableBuilder(
      valueListenable: window.shape,
      builder: (context, shape, child) => ClipRRect(
        borderRadius: _corners,
        clipBehavior: shape == WindowShape.floating
            ? Clip.antiAlias
            : Clip.none,
        child: Stack(
          fit: StackFit.expand,
          children: [
            child!,
            Positioned(
              top: 0,
              right: isWide ? 14 : 10,
              height: height,
              child: _Controls(window, isMaximized: shape.isMaximized),
            ),
          ],
        ),
      ),
      child: _DragArea(
        window: window,
        height: height,
        child: MediaQuery(
          data: isWide
              ? media
              : media.copyWith(
                  padding: media.padding.copyWith(top: _narrowBar),
                  viewPadding: media.viewPadding.copyWith(top: _narrowBar),
                ),
          child: child,
        ),
      ),
    );
  }
}

extension on WindowShape {
  bool get isMaximized => this == WindowShape.maximized;
}

/// Around the app, so that whatever has a use for a click or a drag comes
/// first.
class _DragArea extends StatefulWidget {
  const _DragArea({
    required this.window,
    required this.height,
    required this.child,
  });

  final AppWindow window;
  final double height;
  final Widget child;

  @override
  State<_DragArea> createState() => _DragAreaState();
}

class _DragAreaState extends State<_DragArea> {
  Duration? _clickedAt;
  Offset _clicked = Offset.zero;
  final _clock = Stopwatch()..start();

  bool _isInside(PointerEvent event) => event.localPosition.dy < widget.height;

  /// A recognizer for double clicks would delay every button in the bars.
  void _onClick(TapUpDetails details) {
    final now = _clock.elapsed;
    final before = _clickedAt;
    final isSecond =
        before != null &&
        now - before < kDoubleTapTimeout &&
        (details.globalPosition - _clicked).distance < kDoubleTapSlop / 4;
    _clickedAt = isSecond ? null : now;
    _clicked = details.globalPosition;
    if (isSecond) widget.window.toggleMaximized();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    excludeFromSemantics: true,
    gestures: {
      _BarDrag: GestureRecognizerFactoryWithHandlers<_BarDrag>(
        () => _BarDrag(_isInside),
        (drag) => drag.onStart = (_) => widget.window.move(),
      ),
      _BarClick: GestureRecognizerFactoryWithHandlers<_BarClick>(
        () => _BarClick(_isInside),
        (click) => click.onTapUp = _onClick,
      ),
    },
    child: widget.child,
  );
}

class _BarDrag extends PanGestureRecognizer {
  _BarDrag(this._isInside);

  final bool Function(PointerEvent event) _isInside;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      _isInside(event) && super.isPointerAllowed(event);
}

class _BarClick extends TapGestureRecognizer {
  _BarClick(this._isInside);

  final bool Function(PointerEvent event) _isInside;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _isInside(event) && super.isPointerAllowed(event);
}

enum _Glyph { minimize, maximize, restore, close }

class _Controls extends StatelessWidget {
  const _Controls(this.window, {required this.isMaximized});

  final AppWindow window;
  final bool isMaximized;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: _gap,
    children: [
      _ControlButton(_Glyph.minimize, 'Minimize', window.minimize),
      _ControlButton(
        isMaximized ? _Glyph.restore : _Glyph.maximize,
        isMaximized ? 'Restore' : 'Maximize',
        window.toggleMaximized,
      ),
      _ControlButton(_Glyph.close, 'Close', window.close),
    ],
  );
}

class _ControlButton extends StatefulWidget {
  const _ControlButton(this.glyph, this.label, this.onPressed);

  final _Glyph glyph;
  final String label;
  final VoidCallback onPressed;

  @override
  State<_ControlButton> createState() => _ControlButtonState();
}

class _ControlButtonState extends State<_ControlButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isClose = widget.glyph == _Glyph.close;
    final fill = isClose ? palette.bad : palette.chosen;
    return Semantics(
      button: true,
      label: widget.label,
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: context.motion(Motion.fast),
            width: _button,
            height: _button,
            decoration: BoxDecoration(
              color: _isHovered ? fill : fill.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(9),
            ),
            child: CustomPaint(
              painter: _GlyphPainter(
                widget.glyph,
                _isHovered && isClose ? palette.page : palette.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);

  final _Glyph glyph;
  final Color color;

  static const _size = 10.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.4;
    final area = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: _size,
      height: _size,
    );
    switch (glyph) {
      case _Glyph.minimize:
        canvas.drawLine(area.centerLeft, area.centerRight, paint);
      case _Glyph.maximize:
        canvas.drawRRect(
          RRect.fromRectAndRadius(area, const Radius.circular(2.5)),
          paint,
        );
      case _Glyph.restore:
        const step = 2.5;
        canvas.drawRRect(
          RRect.fromLTRBR(
            area.left,
            area.top + step,
            area.right - step,
            area.bottom,
            const Radius.circular(2),
          ),
          paint,
        );
        canvas.drawPath(
          Path()
            ..moveTo(area.left + step, area.top)
            ..lineTo(area.right - 2, area.top)
            ..quadraticBezierTo(area.right, area.top, area.right, area.top + 2)
            ..lineTo(area.right, area.bottom - step),
          paint,
        );
      case _Glyph.close:
        canvas
          ..drawLine(area.topLeft, area.bottomRight, paint)
          ..drawLine(area.topRight, area.bottomLeft, paint);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
