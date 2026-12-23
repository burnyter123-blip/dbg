import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'theme.dart';

/// A page whose content scrolls below the bars at its top and bottom. Those of
/// the app reach it as the padding of [MediaQuery]; [top] and [bottom] are its
/// own and are added to them, so scrolling content pads itself with
/// [EdgePadding.edges].
///
/// The content fades into a blur at both ends, but only where there is content
/// below a bar.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, this.top, this.bottom, required this.child});

  final Widget? top;
  final Widget? bottom;
  final Widget child;

  static const _highestBar = 400.0;

  @override
  Widget build(BuildContext context) {
    final bars = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      // The one around it has made room for the on-screen keyboard.
      resizeToAvoidBottomInset: false,
      extendBody: bottom != null,
      extendBodyBehindAppBar: top != null,
      appBar: switch (top) {
        final top? => PreferredSize(
          preferredSize: const Size.fromHeight(_highestBar),
          child: Padding(
            padding: EdgeInsets.only(top: max(bars.top, Space.s)),
            child: Material(type: MaterialType.transparency, child: top),
          ),
        ),
        null => null,
      },
      bottomNavigationBar: switch (bottom) {
        final bottom? => Padding(
          padding: EdgeInsets.only(bottom: bars.bottom),
          child: Material(type: MaterialType.transparency, child: bottom),
        ),
        null => null,
      },
      body: _Edges(child: child),
    );
  }
}

/// A list that fits does not move, otherwise it would be stretched below bars
/// that are clear because nothing is below them.
const onlyWhenLonger = ScrollPhysics();

extension EdgePadding on BuildContext {
  /// For text fields in scrolling content: keeps them out from under the bars
  /// when an on-screen keyboard opens.
  EdgeInsets get fieldPadding =>
      MediaQuery.paddingOf(this) + const EdgeInsets.all(Space.xl);

  /// The room that bars take from the page, plus [horizontal] at the sides and
  /// [vertical] at both ends.
  EdgeInsets edges({double horizontal = Space.l, double vertical = Space.m}) {
    final bars = MediaQuery.paddingOf(this);
    return EdgeInsets.fromLTRB(
      bars.left + horizontal,
      max(bars.top, Space.s) + vertical,
      bars.right + horizontal,
      bars.bottom + vertical,
    );
  }
}

class _Edges extends StatefulWidget {
  const _Edges({required this.child});

  final Widget child;

  @override
  State<_Edges> createState() => _EdgesState();
}

class _EdgesState extends State<_Edges> {
  /// How far content reaches below the bars, from 0 to 1.
  final _above = ValueNotifier(0.0);
  final _below = ValueNotifier(0.0);

  static const _fullAfter = 16.0;

  @override
  void dispose() {
    _above.dispose();
    _below.dispose();
    super.dispose();
  }

  bool _measure(ScrollMetrics metrics, int depth) {
    if (depth != 0 || metrics.axis != Axis.vertical) return false;
    final before = (metrics.extentBefore / _fullAfter).clamp(0.0, 1.0);
    final after = (metrics.extentAfter / _fullAfter).clamp(0.0, 1.0);
    final isReversed = metrics.axisDirection == AxisDirection.up;
    _above.value = isReversed ? after : before;
    _below.value = isReversed ? before : after;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final bars = MediaQuery.paddingOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (event) => _measure(event.metrics, event.depth),
          child: NotificationListener<ScrollUpdateNotification>(
            onNotification: (event) => _measure(event.metrics, event.depth),
            child: widget.child,
          ),
        ),
        if (bars.top > 0)
          Align(
            alignment: Alignment.topCenter,
            child: _Edge(bar: bars.top, amount: _above, isTop: true),
          ),
        if (bars.bottom > 0)
          Align(
            alignment: Alignment.bottomCenter,
            child: _Edge(bar: bars.bottom, amount: _below, isTop: false),
          ),
      ],
    );
  }
}

class _Edge extends StatelessWidget {
  const _Edge({required this.bar, required this.amount, required this.isTop});

  final double bar;
  final ValueNotifier<double> amount;
  final bool isTop;

  /// How far the blur runs out into the content.
  static const _fade = 24.0;
  static const _sigma = 12.0;

  @override
  Widget build(BuildContext context) {
    final isPlain = MediaQuery.highContrastOf(context);
    final painter = _EdgePainter(
      amount: amount,
      color: context.colors.surface,
      line: isPlain ? context.colors.outlineVariant : null,
      bar: bar,
      isTop: isTop,
    );
    return IgnorePointer(
      child: SizedBox(
        height: bar + (isPlain ? 0 : _fade),
        width: double.infinity,
        child: isPlain
            ? CustomPaint(painter: painter)
            : ClipRect(
                child: ValueListenableBuilder(
                  valueListenable: amount,
                  // A blur of nothing costs as much as one of something.
                  builder: (context, value, child) => BackdropFilter(
                    enabled: value > 0,
                    filter: ui.ImageFilter.blur(sigmaX: _sigma, sigmaY: _sigma),
                    child: child,
                  ),
                  child: CustomPaint(painter: painter),
                ),
              ),
      ),
    );
  }
}

/// Paints into the layer of the blurred backdrop: first takes the blur away
/// towards the content, then puts the colour of the page over it.
class _EdgePainter extends CustomPainter {
  _EdgePainter({
    required this.amount,
    required this.color,
    required this.line,
    required this.bar,
    required this.isTop,
  }) : super(repaint: amount);

  final ValueNotifier<double> amount;
  final Color color;
  final Color? line;
  final double bar;
  final bool isTop;

  /// Text of the content must not be readable below that of a bar.
  static const _cover = 0.86;

  @override
  void paint(Canvas canvas, Size size) {
    final value = amount.value;
    if (value == 0) return;
    final area = Offset.zero & size;
    if (line case final line?) {
      canvas.drawRect(area, Paint()..color = color);
      final y = isTop ? size.height - 0.5 : 0.5;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()..color = line,
      );
      return;
    }
    final from = isTop ? Offset.zero : Offset(0, size.height);
    final to = isTop ? Offset(0, size.height) : Offset.zero;
    final solid = max(0.0, bar - 8) / size.height;
    ui.Gradient fade(Color color, double opacity) {
      Color at(double part) => color.withValues(alpha: opacity * value * part);
      return ui.Gradient.linear(
        from,
        to,
        [at(1), at(1), at(0.55), at(0.15), at(0)],
        [0, solid, solid + (1 - solid) * 0.4, solid + (1 - solid) * 0.75, 1],
      );
    }

    canvas
      ..drawRect(
        area,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = fade(Colors.black, 1),
      )
      ..drawRect(area, Paint()..shader = fade(color, _cover));
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.amount != amount ||
      old.color != color ||
      old.line != line ||
      old.bar != bar ||
      old.isTop != isTop;
}
