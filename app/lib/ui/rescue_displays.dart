import 'dart:math';

import 'package:flutter/material.dart';

import '../rescue/rescue.dart';
import 'icons.dart';
import 'rescue_overview.dart';
import 'rescue_parts.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The states of the rescue system: good, care, fail, unknown, or empty.
bool _isBad(String state) => state == 'care' || state == 'fail';

Color _colorOf(BuildContext context, String state) => switch (state) {
  'good' => context.palette.good,
  'care' => context.palette.warn,
  'fail' => context.palette.bad,
  _ => context.palette.faint,
};

/// So that the color is never the only sign.
IconData _signOf(String state) => switch (state) {
  'good' => Lucide.circleCheck,
  'care' || 'fail' => Lucide.circleAlert,
  _ => Lucide.circleDashed,
};

String _wordOf(String state) => switch (state) {
  'good' => 'good',
  'care' => 'needs attention',
  'fail' => 'bad',
  _ => 'unknown',
};

double? _part(String percent) => switch (int.tryParse(percent)) {
  final number? => (number / 100).clamp(0, 1),
  null => null,
};

/// A ring of one or more parts around a tinted disc.
class _RingPainter extends CustomPainter {
  _RingPainter(this.parts, this.disc, {required this.line, this.gap = 4});

  /// How much of the ring each takes, and its color.
  final List<(double, Color)> parts;
  final Color disc;
  final double line;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    final radius = (size.shortestSide - line) / 2;
    canvas.drawCircle(middle, radius - line - 1, Paint()..color = disc);
    final sum = parts.fold(0.0, (sum, part) => sum + part.$1);
    // The round ends stand out by half of the line on both sides.
    final space = parts.length > 1 ? (line + gap) / radius : 0.0;
    var turn = -pi / 2;
    for (final (part, color) in parts) {
      final angle = part / sum * 2 * pi;
      canvas.drawArc(
        Rect.fromCircle(center: middle, radius: radius),
        turn + space / 2,
        max(angle - space, 0.001),
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = line,
      );
      turn += angle;
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => true;
}

/// The health of the PC from 0 to 100. Each part of the ring is an area.
class ScoreRing extends StatelessWidget {
  const ScoreRing(this.score, {super.key, this.isWaiting = false});

  final RescueScore score;

  /// The first checks are not over, so there is no number yet.
  final bool isWaiting;

  static const size = 156.0;

  @override
  Widget build(BuildContext context) {
    final number = isWaiting ? null : score.number;
    final palette = context.palette;
    final color = number == null || score.state == 'unknown'
        ? palette.mute
        : _colorOf(context, score.state);
    final style = context.text.headlineLarge!.copyWith(
      fontFamily: 'Geist Mono',
      fontSize: 42,
      height: 1,
      letterSpacing: 0,
      fontWeight: FontWeight.w500,
      color: color,
    );
    return Semantics(
      label: number == null
          ? 'Health of this PC: not known yet'
          : 'Health of this PC: $number of 100, ${_wordOf(score.state)}',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _RingPainter(
            [
              for (final area in score.areas)
                (
                  area.size,
                  area.isKnown
                      ? _colorOf(context, area.state)
                      : palette.faint.withValues(alpha: 0.45),
                ),
            ],
            color.withValues(alpha: 0.13),
            line: 5,
          ),
          child: Center(
            child: number == null
                ? Text('–', style: style)
                : TweenAnimationBuilder(
                    tween: Tween(begin: 0.0, end: number.toDouble()),
                    duration: context.motion(Motion.medium * 2),
                    curve: Motion.curve,
                    builder: (context, value, _) => Text(
                      '${value.round()}',
                      textScaler: TextScaler.noScaling,
                      style: style,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The ring with the names of its areas beside it, or below on a phone.
class RescueHealth extends StatelessWidget {
  const RescueHealth({super.key});

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final score = rescue.score;
    if (score == null) return const SizedBox.shrink();
    final ring = InkWell(
      customBorder: const CircleBorder(),
      onTap: () => openRescue(context, rescue.scoreModule!),
      child: ScoreRing(score, isWaiting: rescue.isLooking),
    );
    return Inset(
      top: 8,
      child: LayoutBuilder(
        builder: (context, room) {
          final isWide = room.maxWidth >= 440 && !context.hasLargeText;
          final columns = context.hasLargeText ? 1 : 2;
          final lines = (score.areas.length / columns).ceil();
          final names = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 20,
            children: [
              for (var column = 0; column < columns; column++)
                Expanded(
                  child: Column(
                    children: [
                      for (final area
                          in score.areas.skip(column * lines).take(lines))
                        _AreaName(area),
                    ],
                  ),
                ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isWide)
                Row(
                  children: [
                    ring,
                    const SizedBox(width: 28),
                    Expanded(child: names),
                  ],
                )
              else ...[
                Center(child: ring),
                const SizedBox(height: 16),
                names,
              ],
              const SizedBox(height: 12),
              Text(score.checked, style: context.text.bodySmall),
            ],
          );
        },
      ),
    );
  }
}

class _AreaName extends StatelessWidget {
  const _AreaName(this.area);

  final RescueArea area;

  @override
  Widget build(BuildContext context) {
    final module = AppScope.of(context).rescue.module(area.module);
    return Semantics(
      button: module != null,
      label:
          '${area.name}, ${_wordOf(area.state)}'
          '${area.cost > 0 ? ', ${area.cost} points less' : ''}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: module == null ? null : () => openRescue(context, module),
        child: Container(
          constraints: BoxConstraints(minHeight: context.isTouch ? 48 : 34),
          child: Row(
            children: [
              Icon(
                _signOf(area.state),
                size: 18,
                color: _colorOf(context, area.state),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  area.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium!.copyWith(
                    color: area.isKnown ? null : context.palette.faint,
                  ),
                ),
              ),
              if (area.cost > 0)
                Text('−${area.cost}', style: context.text.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the score is made of.
class ScoreDetails extends StatelessWidget {
  const ScoreDetails({super.key});

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final score = rescue.score;
    if (score == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: ScoreRing(score, isWaiting: rescue.isLooking)),
        Inset(
          top: 20,
          bottom: 14,
          child: Column(
            children: [
              Text(
                score.text,
                textAlign: TextAlign.center,
                style: context.text.titleMedium,
              ),
              for (final text in [score.advice, score.checked])
                if (text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      text,
                      textAlign: TextAlign.center,
                      style: context.text.bodyMedium!.copyWith(
                        color: context.palette.mute,
                      ),
                    ),
                  ),
            ],
          ),
        ),
        for (final area in score.areas)
          LineButton(
            leading: Icon(
              _signOf(area.state),
              size: context.isTouch ? 22 : 17,
              color: _colorOf(context, area.state),
              semanticLabel: _wordOf(area.state),
            ),
            title: area.name,
            subtitle: area.text,
            trailing: null,
            end: Padding(
              padding: EdgeInsets.only(right: context.isTouch ? 15 : 0),
              child: Text(
                !area.isKnown
                    ? ''
                    : area.cost > 0
                    ? '−${area.cost}'
                    : '0',
                style: context.text.bodyMedium!.copyWith(
                  color: area.cost > 0 ? null : context.palette.faint,
                ),
              ),
            ),
            onTap: switch (rescue.module(area.module)) {
              final module? => () => openRescue(context, module),
              null => null,
            },
          ),
        for (final hint in score.hints) _Hint(hint),
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Inset(top: 16, child: Text(text, style: context.text.bodySmall));
}

/// What a check has found. The kinds of its lines are those of `emit` in the
/// rescue system; unknown ones are left out.
class RescueReport extends StatefulWidget {
  const RescueReport(this.records, {super.key, this.isRunning = false});

  final List<RescueRecord> records;
  final bool isRunning;

  @override
  State<RescueReport> createState() => _RescueReportState();
}

class _RescueReportState extends State<RescueReport> {
  /// Which of the hidden values are shown, by their place.
  final _open = <int>{};

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    var hidden = -1;
    final records = widget.records;
    for (var i = 0; i < records.length; i++) {
      final record = records[i];

      /// This and the ones of the same [kind] after it.
      List<RescueRecord> run(String kind, int from) =>
          records.skip(from).takeWhile((next) => next.kind == kind).toList();

      switch (record.kind) {
        case 'map':
          final pieces = run('piece', i + 1);
          children.add(_DiskMap(pieces));
          i += pieces.length;
        case 'hop':
          final hops = run('hop', i);
          children.add(_Way(hops));
          i += hops.length - 1;
        case 'more':
          final place = ++hidden;
          final values = run('raw', i + 1);
          children.add(
            _More(
              record[0],
              values,
              isOpen: _open.contains(place),
              onTap: () => setState(() {
                if (!_open.remove(place)) _open.add(place);
              }),
            ),
          );
          i += values.length;
        case 'event':
          children.add(
            _Event(
              record,
              hasNext: i + 1 < records.length && records[i + 1].kind == 'event',
            ),
          );
        case 'progress':
          if (widget.isRunning) children.add(_Progress(record));
        default:
          if (_line(context, record, isFirst: i <= 1) case final line?) {
            children.add(line);
          }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget? _line(
    BuildContext context,
    RescueRecord record, {
    required bool isFirst,
  }) => switch (record.kind) {
    'part' => _Part(record, isFirst: isFirst),
    'row' || 'good' => Fact(record[0], record[1]),
    'care' ||
    'fail' => Fact(record[0], record[1], color: _colorOf(context, record.kind)),
    'meter' => _Meter(record),
    'scale' => _Meter(record, isComparison: true),
    'condition' => _Condition(record),
    'entry' => _Entry(record),
    'group' => _Group(record, isFirst: isFirst),
    'line' || 'raw' => ConsoleLine('${record[0]} ${record[1]}'.trim()),
    'hint' => _Hint(record[0]),
    _ => null,
  };
}

/// part NAME MORE ICON
class _Part extends StatelessWidget {
  const _Part(this.record, {required this.isFirst});

  final RescueRecord record;
  final bool isFirst;

  @override
  Widget build(BuildContext context) => Inset(
    top: isFirst ? 0 : 30,
    bottom: 8,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (partIcon(record[2]) case final icon?)
          Padding(
            padding: const EdgeInsets.only(top: 1, right: 11),
            child: Icon(icon, size: 19, color: context.palette.mute),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(record[0], style: context.text.titleSmall),
              ),
              if (record[1].isNotEmpty)
                Text(record[1], style: context.text.bodySmall),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Bar extends StatelessWidget {
  const _Bar(this.part, this.color);

  final double part;
  final Color color;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(3),
    child: ColoredBox(
      color: context.palette.chosen,
      child: SizedBox(
        height: 6,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: FractionallySizedBox(
            widthFactor: max(part, 0.008),
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// meter NAME VALUE PERCENT STATE MEANING, scale NAME VALUE PERCENT
class _Meter extends StatelessWidget {
  const _Meter(this.record, {this.isComparison = false});

  final RescueRecord record;
  final bool isComparison;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final state = record[3];
    final meaning = isComparison ? '' : record[4];
    final value = Text(record[1], style: context.text.bodyMedium);
    final name = Text(
      record[0],
      style: context.text.bodyMedium!.copyWith(color: palette.mute),
    );
    final sign = _isBad(state)
        ? Icon(
            _signOf(state),
            size: 17,
            color: _colorOf(context, state),
            semanticLabel: _wordOf(state),
          )
        : null;
    return Inset(
      top: 9,
      bottom: 9,
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              children: [
                name,
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    ?sign,
                    Flexible(child: value),
                  ],
                ),
              ],
            ),
            if (_part(record[2]) case final part?)
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: _Bar(
                  part,
                  isComparison
                      ? palette.faint.withValues(alpha: 0.6)
                      : state.isEmpty
                      ? palette.mute
                      : _colorOf(context, state),
                ),
              ),
            if (meaning.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(meaning, style: context.text.bodySmall),
              ),
          ],
        ),
      ),
    );
  }
}

/// condition PERCENT STATE TEXT MEANING
class _Condition extends StatelessWidget {
  const _Condition(this.record);

  final RescueRecord record;

  @override
  Widget build(BuildContext context) {
    final state = record[1];
    final color = _colorOf(context, state);
    final part = _part(record[0]);
    return Inset(
      top: 6,
      bottom: 12,
      child: MergeSemantics(
        child: Row(
          children: [
            SizedBox.square(
              dimension: 64,
              child: CustomPaint(
                painter: _RingPainter(
                  [(1, part == null ? color : context.palette.chosen)],
                  color.withValues(alpha: 0.13),
                  line: 4,
                ),
                foregroundPainter: part == null || part == 0
                    ? null
                    : _RingPainter(
                        [(part, color), (1 - part, Colors.transparent)],
                        Colors.transparent,
                        line: 4,
                        gap: -4,
                      ),
                child: Center(
                  child: part == null
                      ? Icon(
                          _isBad(state)
                              ? Lucide.circleAlert
                              : state == 'good'
                              ? Lucide.check
                              : Lucide.circleDashed,
                          size: 22,
                          color: color,
                        )
                      : Text(
                          record[0],
                          textScaler: TextScaler.noScaling,
                          semanticsLabel: '${record[0]} percent',
                          style: context.text.titleMedium!.copyWith(
                            color: color,
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(record[2], style: context.text.titleMedium),
                  if (record[3].isNotEmpty)
                    Text(record[3], style: context.text.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// piece NAME BYTES KIND WORDS USED LABEL
class _DiskMap extends StatelessWidget {
  const _DiskMap(this.pieces);

  final List<RescueRecord> pieces;

  /// The kinds of partitions. Two hues that nobody confuses, and greys: green,
  /// yellow and red are only for states.
  static Color _color(BuildContext context, String kind) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = context.palette;
    return switch (kind) {
      'windows' => Color(isDark ? 0xFF338CED : 0xFF257DE0),
      'linux' => Color(isDark ? 0xFFE24D8B : 0xFFC93A78),
      'data' => palette.mute,
      'free' => palette.chosen,
      _ => palette.faint.withValues(alpha: 0.7),
    };
  }

  static Widget _piece(BuildContext context, RescueRecord piece) => CustomPaint(
    painter: _PiecePainter(
      _color(context, piece[2]),
      isLocked: piece[2] == 'locked',
      used: _part(piece[4]),
    ),
    child: const SizedBox.expand(),
  );

  @override
  Widget build(BuildContext context) {
    final sum = pieces.fold(0.0, (sum, piece) => sum + _bytes(piece));
    return Inset(
      top: 4,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 36,
                child: LayoutBuilder(
                  builder: (context, room) => Row(
                    spacing: 2,
                    children: [
                      for (final piece in pieces)
                        Expanded(
                          // The smallest ones still have to be seen.
                          flex: max(
                            _bytes(piece) / sum * 1000,
                            6000 / room.maxWidth,
                          ).round(),
                          child: _piece(context, piece),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final piece in pieces) _line(context, piece),
        ],
      ),
    );
  }

  static double _bytes(RescueRecord piece) => double.tryParse(piece[1]) ?? 0;

  Widget _line(BuildContext context, RescueRecord piece) {
    final small = context.text.bodySmall;
    final title = piece[5].isNotEmpty ? piece[5] : piece[0];
    final words = [
      if (title.isNotEmpty) piece[3],
      if (piece[5].isNotEmpty) piece[0],
    ].where((word) => word.isNotEmpty).join(', ');
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SizedBox.square(
                dimension: 12,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: _piece(
                    context,
                    RescueRecord('piece', ['', '', piece[2]]),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? piece[3] : title,
                    style: context.text.bodyMedium!.copyWith(
                      color: title.isEmpty ? context.palette.mute : null,
                    ),
                  ),
                  if (words.isNotEmpty) Text(words, style: small),
                ],
              ),
            ),
            if (piece[4].isNotEmpty) ...[
              const SizedBox(width: 12),
              Text('${piece[4]}% used', style: context.text.bodyMedium),
            ],
          ],
        ),
      ),
    );
  }
}

/// What is used is full, the rest pale. A locked one has stripes, because what
/// is in it cannot be seen.
class _PiecePainter extends CustomPainter {
  _PiecePainter(this.color, {required this.isLocked, this.used});

  final Color color;
  final bool isLocked;
  final double? used;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    final paint = Paint()..color = color;
    if (isLocked) {
      canvas
        ..clipRect(all)
        ..drawRect(all, Paint()..color = color.withValues(alpha: 0.25));
      final stripe = paint
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke;
      for (var x = 0.0; x < size.width + size.height; x += 8) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x - size.height, size.height),
          stripe,
        );
      }
    } else if (used case final used?) {
      canvas
        ..drawRect(all, Paint()..color = color.withValues(alpha: 0.35))
        ..drawRect(Offset.zero & Size(size.width * used, size.height), paint);
    } else {
      canvas.drawRect(all, paint);
    }
  }

  @override
  bool shouldRepaint(_PiecePainter old) =>
      old.color != color || old.used != used || old.isLocked != isLocked;
}

/// hop NAME STATE VALUE: the way to the internet, up to where it is broken.
class _Way extends StatelessWidget {
  const _Way(this.hops);

  final List<RescueRecord> hops;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget line(RescueRecord? hop) => Expanded(
      child: hop == null
          ? const SizedBox.shrink()
          : CustomPaint(
              size: const Size(double.infinity, 2),
              painter: _LinePainter(
                hop[1] == 'good' || hop[1] == 'care'
                    ? palette.good
                    : palette.faint,
                isBroken: hop[1] == 'unknown' || hop[1] == 'fail',
              ),
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Inset(
          top: 4,
          bottom: 14,
          child: ExcludeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, hop) in hops.indexed)
                  Expanded(
                    child: Column(
                      children: [
                        Row(
                          spacing: 5,
                          children: [
                            line(index == 0 ? null : hop),
                            _Stop(hop[1]),
                            line(hops.elementAtOrNull(index + 1)),
                          ],
                        ),
                        const SizedBox(height: 7),
                        FitText(
                          hop[0],
                          style: context.text.bodySmall!.copyWith(
                            color: hop[1] == 'unknown'
                                ? palette.faint
                                : palette.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        for (final hop in hops)
          if (hop[2].isNotEmpty)
            Fact(
              hop[0],
              hop[2],
              color: _isBad(hop[1]) ? _colorOf(context, hop[1]) : null,
            ),
      ],
    );
  }
}

class _Stop extends StatelessWidget {
  const _Stop(this.state);

  final String state;

  @override
  Widget build(BuildContext context) {
    final color = _colorOf(context, state);
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.13),
        border: Border.all(
          color: state == 'unknown' ? context.palette.chosen : color,
          width: 2,
        ),
      ),
      child: state == 'unknown'
          ? null
          : Icon(
              _isBad(state) ? Lucide.circleAlert : Lucide.check,
              size: 17,
              color: color,
            ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.color, {required this.isBroken});

  final Color color;
  final bool isBroken;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    final step = isBroken ? 7.0 : size.width;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(
        Offset(x, 1),
        Offset(min(isBroken ? x + 3.5 : size.width, size.width), 1),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.color != color || old.isBroken != isBroken;
}

/// entry NUMBER NAME STATE TEXT
class _Entry extends StatelessWidget {
  const _Entry(this.record);

  final RescueRecord record;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isFirst = record[2] == 'good';
    final isOff = record[2] == 'unknown';
    return Inset(
      top: 7,
      bottom: 7,
      child: MergeSemantics(
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isFirst
                    ? palette.good.withValues(alpha: 0.13)
                    : palette.fill,
              ),
              child: Text(
                record[0],
                textScaler: TextScaler.noScaling,
                style: context.text.bodySmall!.copyWith(
                  color: isFirst
                      ? palette.good
                      : isOff
                      ? palette.faint
                      : palette.ink,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record[1],
                    style: context.text.bodyMedium!.copyWith(
                      color: isOff ? palette.faint : null,
                    ),
                  ),
                  if (record[3].isNotEmpty)
                    Text(record[3], style: context.text.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// group NAME COUNT STATE MEANING
class _Group extends StatelessWidget {
  const _Group(this.record, {required this.isFirst});

  final RescueRecord record;
  final bool isFirst;

  @override
  Widget build(BuildContext context) => Inset(
    top: isFirst ? 0 : 20,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          _isBad(record[2]) ? Lucide.circleAlert : Lucide.circleCheck,
          size: 19,
          color: _colorOf(context, record[2]),
          semanticLabel: _isBad(record[2]) ? _wordOf(record[2]) : 'harmless',
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  text: record[0],
                  children: [
                    TextSpan(
                      text: record[1] == '1'
                          ? '  once'
                          : '  ${record[1]} times',
                      style: context.text.bodySmall,
                    ),
                  ],
                ),
                style: context.text.titleSmall,
              ),
              Text(
                record[3],
                style: context.text.bodyMedium!.copyWith(
                  color: context.palette.mute,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// event WHEN STATE TITLE TEXT MEANING, on a line of time.
class _Event extends StatelessWidget {
  const _Event(this.record, {required this.hasNext});

  final RescueRecord record;
  final bool hasNext;

  @override
  Widget build(BuildContext context) {
    final small = context.text.bodySmall;
    return Inset(
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 11,
              child: Column(
                children: [
                  const SizedBox(height: 6),
                  Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      color: _colorOf(context, record[1]),
                      shape: BoxShape.circle,
                    ),
                  ),
                  if (hasNext)
                    Expanded(
                      child: Container(width: 1, color: context.palette.line),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 22),
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(record[2], style: context.text.titleSmall),
                      Text('${record[0]}, ${record[3]}', style: small),
                      if (record[4].isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            record[4],
                            style: context.text.bodyMedium!.copyWith(
                              color: context.palette.mute,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// progress PERCENT TEXT
class _Progress extends StatelessWidget {
  const _Progress(this.record);

  final RescueRecord record;

  @override
  Widget build(BuildContext context) => Inset(
    bottom: 12,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Bar(_part(record[0]) ?? 0, context.palette.main),
        const SizedBox(height: 8),
        Text(record[1], style: context.text.bodySmall),
      ],
    ),
  );
}

/// more NAME, and the values that only appear when somebody asks for them.
class _More extends StatelessWidget {
  const _More(
    this.title,
    this.values, {
    required this.isOpen,
    required this.onTap,
  });

  final String title;
  final List<RescueRecord> values;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: isOpen,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LineButton(
          title: title,
          isMuted: true,
          trailing: isOpen ? Lucide.chevronDown : Lucide.chevronRight,
          onTap: onTap,
        ),
        Unfold(
          isOpen: isOpen,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final value in values)
                value[1].isEmpty
                    ? ConsoleLine(value[0])
                    : Fact(value[0], value[1]),
            ],
          ),
        ),
      ],
    ),
  );
}
