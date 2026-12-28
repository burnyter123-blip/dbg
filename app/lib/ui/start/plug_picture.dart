import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';

class PlugPicture extends StatefulWidget {
  const PlugPicture({super.key, required this.startsPlugged});

  final bool startsPlugged;

  @override
  State<PlugPicture> createState() => _PlugPictureState();
}

class _PlugPictureState extends State<PlugPicture>
    with SingleTickerProviderStateMixin {
  late final _time = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _time.value = _PlugPainter.held;
      _time.stop();
    } else if (!_time.isAnimating) {
      _time.repeat();
    }
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: 'The dongle goes into the USB port while its button is held',
    child: AspectRatio(
      aspectRatio: 2,
      child: CustomPaint(
        painter: _PlugPainter(
          _time,
          context.palette,
          context.text.bodySmall!,
          startsPlugged: widget.startsPlugged,
        ),
      ),
    ),
  );
}

class _PlugPainter extends CustomPainter {
  _PlugPainter(
    this.time,
    this.palette,
    this.label, {
    required this.startsPlugged,
  }) : super(repaint: time);

  static const held = 0.42;

  final Animation<double> time;
  final Palette palette;
  final TextStyle label;
  final bool startsPlugged;

  static double _between(double value, double from, double to) => Curves
      .easeInOutCubic
      .transform(((value - from) / (to - from)).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 320;
    canvas.scale(unit);
    final t = time.value;
    final out = startsPlugged ? _between(t, 0.04, 0.2) : 1.0;
    final back = _between(t, 0.46, 0.66);
    final away = out * (1 - back);
    final press = _between(t, 0.26, 0.36) * (1 - _between(t, 0.82, 0.92));

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..color = palette.ink;
    final soft = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = palette.faint;
    final fill = Paint()..color = palette.card;

    final host = RRect.fromRectAndCorners(
      const Rect.fromLTWH(236, 22, 120, 116),
      topLeft: const Radius.circular(18),
      bottomLeft: const Radius.circular(18),
    );
    canvas.drawRRect(host, Paint()..color = palette.fill);
    canvas.drawRRect(host, soft);
    final slot = RRect.fromRectAndRadius(
      const Rect.fromLTWH(232, 68, 10, 24),
      const Radius.circular(3),
    );
    canvas.drawRRect(slot, Paint()..color = palette.page);
    canvas.drawRRect(slot, soft);

    canvas.save();
    canvas.translate(-74 * away, 0);
    final plug = RRect.fromRectAndRadius(
      const Rect.fromLTWH(196, 70, 40, 20),
      const Radius.circular(3),
    );
    canvas.drawRRect(plug, Paint()..color = palette.fill);
    canvas.drawRRect(plug, line);
    canvas.drawLine(const Offset(214, 76), const Offset(226, 76), soft);
    canvas.drawLine(const Offset(214, 84), const Offset(226, 84), soft);
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(86, 56, 112, 48),
      const Radius.circular(12),
    );
    canvas.drawRRect(body, fill);
    canvas.drawRRect(body, line);
    final screen = RRect.fromRectAndRadius(
      const Rect.fromLTWH(132, 68, 52, 24),
      const Radius.circular(4),
    );
    canvas.drawRRect(screen, Paint()..color = palette.fill);
    canvas.drawRRect(screen, soft);

    const button = Offset(108, 80);
    canvas.drawCircle(
      button,
      16 + 6 * sin(t * 2 * pi * 6).abs() * press,
      Paint()..color = palette.main.withValues(alpha: 0.16 * press),
    );
    canvas.drawCircle(
      button,
      8,
      Paint()..color = Color.lerp(palette.card, palette.main, press)!,
    );
    canvas.drawCircle(button, 8, line);
    canvas.restore();

    final hint = TextPainter(
      text: TextSpan(
        text: press > 0.5
            ? 'Hold the button'
            : back > 0.99
            ? 'Let go'
            : '',
        style: label.copyWith(fontSize: 12, color: palette.mute),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    hint.paint(canvas, Offset(108 - 74 * away - hint.width / 2, 116));
  }

  @override
  bool shouldRepaint(_PlugPainter old) =>
      old.palette != palette || old.startsPlugged != startsPlugged;
}
