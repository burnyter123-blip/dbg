import 'dart:math';

import 'package:flutter/material.dart';

import '../app_state.dart';
import 'common.dart';
import 'theme.dart';

/// Whether one part of the way from this app to the client is there.
enum _Hop { off, busy, on }

({_Hop device, _Hop agent}) _hops(AppState state) => (
  device: switch (state.phase) {
    LinkPhase.disconnected => _Hop.off,
    LinkPhase.connecting => _Hop.busy,
    LinkPhase.connected => _Hop.on,
  },
  agent: state.agent != null
      ? _Hop.on
      : state.agentIsConnecting
      ? _Hop.busy
      : _Hop.off,
);

/// The state of the connection, on every page: the device and behind it the
/// client, with the rights of the agent. Opens the Device page.
class ConnectionButton extends StatelessWidget {
  const ConnectionButton({
    super.key,
    required this.isSelected,
    required this.onTap,
    this.isStacked = false,
  });

  final bool isSelected;

  /// The rights get a line of their own.
  final bool isStacked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final hops = _hops(state);
    final style = context.text.labelMedium!;
    final isConnected = state.phase == LinkPhase.connected;
    final device = Text(
      switch (state.phase) {
        LinkPhase.disconnected => 'No device',
        LinkPhase.connecting => 'Connecting to ${state.device!.name}',
        LinkPhase.connected => state.device!.name,
      },
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final lineHeight = MediaQuery.textScalerOf(
      context,
    ).scale(style.fontSize! * style.height!);
    return Semantics(
      button: true,
      selected: isSelected,
      child: Tooltip(
        message: 'Device',
        child: Material(
          color: isSelected
              ? context.colors.primaryContainer
              : context.colors.surfaceContainer,
          borderRadius: const BorderRadius.all(Corner.control),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: touchTarget),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.m,
                  vertical: 5,
                ),
                child: Center(
                  heightFactor: 1,
                  child: CustomPaint(
                    painter: _RailPainter(
                      device: _color(context, hops.device),
                      agent: isConnected ? _color(context, hops.agent) : null,
                      line: context.colors.outline,
                      isWhole: hops.agent == _Hop.on,
                      lineHeight: lineHeight,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [device, if (isConnected) _client(context)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Color _color(BuildContext context, _Hop hop) => switch (hop) {
    _Hop.off => context.states.off,
    _Hop.busy => context.states.busy,
    _Hop.on => context.states.good,
  };

  Widget _client(BuildContext context) {
    final state = AppScope.of(context);
    final style = context.text.labelMedium!;
    final muted = style.copyWith(color: context.colors.onSurfaceVariant);
    final agent = state.agent;
    if (agent == null) {
      return Text(
        state.agentIsConnecting ? 'Connecting to agent' : 'No agent',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: muted,
      );
    }
    final name = Text(
      '${agent.name}, ${agent.user}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final rights = agent.elevated
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: context.states.elevated,
              borderRadius: BorderRadius.circular(6),
            ),
            child: FitText(
              agent.rights,
              style: style.copyWith(color: context.states.onElevated),
            ),
          )
        : FitText(agent.rights, style: muted);
    if (isStacked || context.hasLargeText) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [name, rights],
      );
    }
    // The rights matter more than the name, so the name gives way.
    return LayoutBuilder(
      builder: (context, size) => Row(
        children: [
          Flexible(child: name),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: size.maxWidth * 0.72),
            child: rights,
          ),
        ],
      ),
    );
  }
}

/// The device and the client as two dots, joined once the agent answers.
class _RailPainter extends CustomPainter {
  const _RailPainter({
    required this.device,
    required this.agent,
    required this.line,
    required this.isWhole,
    required this.lineHeight,
  });

  final Color device;
  final Color? agent;
  final Color line;
  final bool isWhole;
  final double lineHeight;

  static const _x = 5.0;
  static const _radius = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final first = Offset(_x, agent == null ? size.height / 2 : lineHeight / 2);
    if (agent case final agent?) {
      final second = Offset(_x, lineHeight * 1.5);
      canvas
        ..drawLine(
          first + const Offset(0, _radius + 1.5),
          second - const Offset(0, _radius + 1.5),
          Paint()
            ..color = isWhole ? device : line.withValues(alpha: 0.5)
            ..strokeWidth = 2,
        )
        ..drawCircle(second, _radius, Paint()..color = agent);
    }
    canvas.drawCircle(first, _radius, Paint()..color = device);
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.device != device ||
      old.agent != agent ||
      old.line != line ||
      old.isWhole != isWhole ||
      old.lineHeight != lineHeight;
}

/// Stops every running call. Only there while something runs.
class StopButton extends StatelessWidget {
  const StopButton({super.key, this.isExpanded = false});

  final bool isExpanded;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final running = state.running.length;
    if (running == 0) return const SizedBox.shrink();
    final button = TextButton(
      onPressed: () {
        context.thud();
        state.stopEverything();
      },
      style: TextButton.styleFrom(
        backgroundColor: context.states.badContainer,
        foregroundColor: context.states.bad,
        padding: const EdgeInsets.symmetric(horizontal: Space.m),
      ),
      child: FitText(running == 1 ? 'Stop' : 'Stop all ($running)'),
    );
    return isExpanded
        ? SizedBox(width: double.infinity, child: button)
        : button;
  }
}

/// Cannot be missed while the simulator is in use.
class SimulatedBar extends StatelessWidget {
  const SimulatedBar({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppScope.of(context).isSimulated) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, 0),
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 6),
      decoration: BoxDecoration(
        color: context.states.simulated,
        borderRadius: const BorderRadius.all(Corner.key),
      ),
      child: Text(
        'Simulated device. Commands and file changes are real and happen on '
        'this ${context.host}.',
        style: context.text.labelMedium!.copyWith(
          color: context.states.onSimulated,
        ),
      ),
    );
  }
}

/// The way to the client as a picture: this app, the device with its display,
/// and the PC. Below it is what to do next.
class ConnectionCard extends StatelessWidget {
  const ConnectionCard({
    super.key,
    required this.isScanning,
    required this.title,
    required this.children,
  });

  final bool isScanning;
  final String title;
  final List<Widget> children;

  static const _pictureHeight = 92.0;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final states = context.states;
    final hops = _hops(state);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Space.l),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [states.cardTop, states.cardBottom],
        ),
        borderRadius: const BorderRadius.all(Corner.sheet),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle.merge(
          style: context.text.bodyMedium!.copyWith(color: states.onCardMuted),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExcludeSemantics(
                child: _Chain(
                  height: _pictureHeight,
                  device: isScanning ? _Hop.busy : hops.device,
                  agent: hops.agent,
                  display: switch (state.phase) {
                    LinkPhase.disconnected => 'rdbg',
                    _ => state.device!.name,
                  },
                  isPhone: context.isPhone,
                ),
              ),
              const SizedBox(height: Space.s),
              Text(
                title,
                style: context.text.titleLarge!.copyWith(color: states.onCard),
              ),
              ...children,
            ],
          ),
        ),
      ),
    );
  }

  /// For the main button on the card.
  static ButtonStyle mainButton(BuildContext context) => FilledButton.styleFrom(
    backgroundColor: context.states.onCard,
    foregroundColor: context.states.cardBottom,
  );

  static ButtonStyle quietButton(BuildContext context) =>
      OutlinedButton.styleFrom(
        backgroundColor: context.states.onCard.withValues(alpha: 0.14),
        foregroundColor: context.states.onCard,
        side: BorderSide(color: context.states.onCard.withValues(alpha: 0.35)),
      );
}

class _Chain extends StatefulWidget {
  const _Chain({
    required this.height,
    required this.device,
    required this.agent,
    required this.display,
    required this.isPhone,
  });

  final double height;
  final _Hop device;
  final _Hop agent;
  final String display;
  final bool isPhone;

  @override
  State<_Chain> createState() => _ChainState();
}

class _ChainState extends State<_Chain> with SingleTickerProviderStateMixin {
  late final _signal = AnimationController(vsync: this, duration: Motion.chain);

  @override
  void dispose() {
    _signal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Moves only while the operator waits for something.
    final isBusy = widget.device == _Hop.busy || widget.agent == _Hop.busy;
    if (isBusy && !MediaQuery.disableAnimationsOf(context)) {
      if (!_signal.isAnimating) _signal.repeat();
    } else if (_signal.isAnimating) {
      _signal.reset();
    }
    return RepaintBoundary(
      child: CustomPaint(
        size: Size(double.infinity, widget.height),
        painter: _ChainPainter(
          signal: _signal,
          device: widget.device,
          agent: widget.agent,
          display: widget.display,
          isPhone: widget.isPhone,
        ),
      ),
    );
  }
}

class _ChainPainter extends CustomPainter {
  _ChainPainter({
    required this.signal,
    required this.device,
    required this.agent,
    required this.display,
    required this.isPhone,
  }) : super(repaint: signal);

  final Animation<double> signal;
  final _Hop device;
  final _Hop agent;
  final String display;
  final bool isPhone;

  static const _off = Color(0x80FFFFFF);
  static const _on = Color(0xFFFFFFFF);
  static const _case = Color(0xFF14181B);
  static const _glass = Color(0xFF04121E);
  static const _lit = Color(0xFFA9DBFF);
  static const _metal = [
    Color(0xFFF1F3F5),
    Color(0xFFB4BCC3),
    Color(0xFFDDE1E5),
  ];
  static const _led = {
    _Hop.off: Color(0xFF7D8790),
    _Hop.busy: Color(0xFFFFC857),
    _Hop.on: Color(0xFF6BE389),
  };

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    // Smaller on small phones, never larger than life.
    final scale = (size.width / 330).clamp(0.72, 1.15);
    final here = isPhone
        ? Rect.fromCenter(
            center: Offset(17 * scale, y),
            width: 30 * scale,
            height: 56 * scale,
          )
        : Rect.fromCenter(
            center: Offset(30 * scale, y),
            width: 56 * scale,
            height: 38 * scale,
          );
    final pc = Rect.fromCenter(
      center: Offset(size.width - 38 * scale, y - 5 * scale),
      width: 72 * scale,
      height: 50 * scale,
    );
    final middle = (here.right + pc.left) / 2;
    final body = Rect.fromCenter(
      center: Offset(middle - 10 * scale, y),
      width: 104 * scale,
      height: 42 * scale,
    );
    final plug = Rect.fromLTWH(
      body.right,
      y - 12 * scale,
      22 * scale,
      24 * scale,
    );
    _paintHere(canvas, here, scale);
    _paintPc(canvas, pc, scale);
    _paintRadio(canvas, here.right, body.left, y, scale);
    _paintCable(canvas, plug.right, pc.left, y, scale);
    _paintDevice(canvas, body, plug, scale);
  }

  static Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _paintHere(Canvas canvas, Rect area, double scale) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(area, Radius.circular(6 * scale)),
      _stroke(_on, 2.2 * scale),
    );
    if (isPhone) {
      canvas.drawLine(
        Offset(area.center.dx - 4 * scale, area.bottom - 6 * scale),
        Offset(area.center.dx + 4 * scale, area.bottom - 6 * scale),
        _stroke(_on, 2 * scale),
      );
    } else {
      canvas.drawLine(
        area.bottomLeft + Offset(-5 * scale, 6 * scale),
        area.bottomRight + Offset(5 * scale, 6 * scale),
        _stroke(_on, 2.2 * scale),
      );
    }
  }

  void _paintPc(Canvas canvas, Rect area, double scale) {
    final color = agent == _Hop.on ? _on : _off;
    final screen = RRect.fromRectAndRadius(area, Radius.circular(6 * scale));
    final stand = area.bottomCenter + Offset(0, 12 * scale);
    canvas
      ..drawRRect(screen, _stroke(color, 2.2 * scale))
      ..drawLine(area.bottomCenter, stand, _stroke(color, 2.2 * scale))
      ..drawLine(
        stand - Offset(13 * scale, 0),
        stand + Offset(13 * scale, 0),
        _stroke(color, 2.2 * scale),
      );
    if (agent == _Hop.off) return;
    // The window of the agent, which the client always shows.
    final window = Rect.fromLTWH(
      area.left + 12 * scale,
      area.top + 11 * scale,
      area.width - 24 * scale,
      area.height - 22 * scale,
    );
    final lines = agent == _Hop.on ? const [0.72, 0.45] : const [0.3];
    canvas.drawRRect(
      RRect.fromRectAndRadius(window, Radius.circular(3 * scale)),
      Paint()..color = _on.withValues(alpha: 0.18),
    );
    for (final (index, length) in lines.indexed) {
      final start = window.topLeft + Offset(6 * scale, (9 + index * 9) * scale);
      canvas.drawLine(
        start,
        start + Offset((window.width - 12 * scale) * length, 0),
        _stroke(_led[agent]!, 2.4 * scale),
      );
    }
  }

  /// Bluetooth: dots, because there is no cable.
  void _paintRadio(
    Canvas canvas,
    double left,
    double right,
    double y,
    double scale,
  ) {
    const count = 4;
    final step = (right - left) / (count + 1);
    for (var index = 0; index < count; index++) {
      final distance = (signal.value * (count + 2) - 1 - index).abs();
      final glow = max(0.0, 1 - distance);
      final (color, radius) = switch (device) {
        _Hop.off => (_off, 1.8),
        _Hop.on => (_on, 2.4),
        _Hop.busy => (Color.lerp(_off, _on, glow)!, 1.8 + glow * 1.4),
      };
      canvas.drawCircle(
        Offset(left + step * (index + 1), y),
        radius * scale,
        Paint()..color = color,
      );
    }
  }

  void _paintCable(
    Canvas canvas,
    double left,
    double right,
    double y,
    double scale,
  ) {
    final start = left + 5 * scale;
    final end = right - 5 * scale;
    if (agent == _Hop.on) {
      canvas.drawLine(
        Offset(start, y),
        Offset(end, y),
        _stroke(_on, 2.4 * scale),
      );
      return;
    }
    for (var x = start; x < end; x += 7 * scale) {
      canvas.drawLine(
        Offset(x, y),
        Offset(min(x + 3 * scale, end), y),
        _stroke(device == _Hop.on ? _on : _off, 2 * scale),
      );
    }
  }

  void _paintDevice(Canvas canvas, Rect body, Rect plug, double scale) {
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(plug, Radius.circular(2 * scale)),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: _metal,
          ).createShader(plug),
      )
      ..drawRect(
        Rect.fromLTWH(
          plug.left + 9 * scale,
          plug.top + 5 * scale,
          5 * scale,
          4 * scale,
        ),
        Paint()..color = const Color(0xFF59636C),
      )
      ..drawRect(
        Rect.fromLTWH(
          plug.left + 9 * scale,
          plug.bottom - 9 * scale,
          5 * scale,
          4 * scale,
        ),
        Paint()..color = const Color(0xFF59636C),
      );
    final shell = RRect.fromRectAndRadius(body, Radius.circular(9 * scale));
    canvas
      ..drawRRect(shell, Paint()..color = _case)
      ..drawRRect(shell.deflate(0.5), _stroke(const Color(0x40FFFFFF), 1));
    final led = Offset(body.right - 10 * scale, body.center.dy);
    canvas.drawCircle(
      led,
      3 * scale,
      Paint()
        ..color =
            _led[device == _Hop.on
                ? agent == _Hop.on
                      ? _Hop.on
                      : _Hop.busy
                : device]!,
    );
    final display = Rect.fromLTRB(
      body.left + 7 * scale,
      body.top + 7 * scale,
      body.right - 20 * scale,
      body.bottom - 7 * scale,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(display, Radius.circular(3 * scale)),
      Paint()..color = _glass,
    );
    TextPainter write(double fontSize) => TextPainter(
      text: TextSpan(
        text: this.display,
        style: monospace.copyWith(
          fontSize: fontSize,
          height: 1,
          fontWeight: FontWeight.w600,
          color: device == _Hop.off ? _lit.withValues(alpha: 0.55) : _lit,
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    final room = display.width - 6 * scale;
    final size = 12.5 * scale;
    var text = write(size);
    if (text.width > room) {
      final smaller = size * room / text.width;
      text.dispose();
      text = write(smaller);
    }
    text
      ..paint(canvas, display.center - Offset(text.width / 2, text.height / 2))
      ..dispose();
  }

  @override
  bool shouldRepaint(_ChainPainter old) =>
      old.device != device ||
      old.agent != agent ||
      old.display != display ||
      old.isPhone != isPhone;
}
