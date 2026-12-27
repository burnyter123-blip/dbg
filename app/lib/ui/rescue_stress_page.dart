import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../core/backend.dart';
import '../rescue/rescue.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_displays.dart';
import 'rescue_parts.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

const _lengths = [
  (5, '5 minutes', 'A quick look at heat and faults'),
  (15, '15 minutes', 'Finds most faults'),
  (60, '1 hour', 'For a PC that crashes rarely'),
];

String _lengthWords(int seconds) => switch ((seconds / 60).round()) {
  60 => '1 hour',
  1 => '1 minute',
  final minutes => '$minutes minutes',
};

String _clock(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

class _Tick {
  _Tick(this.record);

  final RescueRecord record;

  int get second => record.number(0);
  int? get heat => int.tryParse(record[1]);
  int get limit => record.number(2);
  int get speed => record.number(3);
  int get clock => record.number(4);
  String get fan => record[5];
  int get highest => record.number(6);
  bool get isAtLimit => limit > 0 && (heat ?? 0) >= limit;
}

class RescueStressPage extends StatefulWidget {
  const RescueStressPage({super.key});

  @override
  State<RescueStressPage> createState() => _RescueStressPageState();
}

class _RescueStressPageState extends State<RescueStressPage> {
  String? _boot;
  List<RescueRecord>? _about;
  String? _problem;

  Rescue get _rescue => AppScope.read(context).rescue;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rescue = AppScope.of(context).rescue;
    if (!rescue.isReady || rescue.boot == _boot) return;
    _boot = rescue.boot;
    unawaited(_look());
  }

  Future<void> _look() async {
    List<RescueRecord>? about;
    String? problem;
    try {
      about = (await _rescue.run('rescue-stress about')).records;
    } on BackendException catch (exception) {
      problem = exception.message;
    }
    if (!mounted) return;
    setState(() {
      _about = about;
      _problem = problem;
    });
  }

  Future<void> _start(RescueModule module, int minutes, String length) async {
    final sure = await confirm(
      context,
      title: 'Test for $length?',
      text:
          'The PC gets hot and loud. If it switches off or restarts during '
          'the test, that is the fault: heat or a weak power supply.',
      action: 'Start',
    );
    if (!sure || !mounted) return;
    _rescue.forgetCutTest();
    await onPc(context, _rescue.start(module, ['$minutes']));
  }

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final module = rescue.ofKind(RescueKind.stress);
    final job = module == null ? null : rescue.shown(module);
    final cut = rescue.cutTest;
    if (!rescue.isReady && cut != null) {
      return PageFrame(
        page: AppPage.rescueStress,
        child: PageScroll(children: [_Cut(cut)]),
      );
    }
    return RescueFrame(
      page: AppPage.rescueStress,
      builder: (context) {
        if (module == null) {
          return const Missing(
            text:
                'The rescue system on the SD card has no stress test. Update '
                'the card with the web flasher: choose “Only the SD card”.',
          );
        }
        if (job != null) {
          return _Test(module, job, onDone: () => unawaited(_look()));
        }
        return PageScroll(
          children: [
            if (cut != null)
              _Cut(cut, onDone: rescue.forgetCutTest)
            else
              ..._begin(module),
          ],
        );
      },
    );
  }

  List<Widget> _begin(RescueModule module) {
    final about = _about ?? const <RescueRecord>[];
    final processor = about.newest('processor');
    final memory = about.newest('memory');
    final heat = about.newest('heat');
    return [
      PageIntro(title: module.title, text: module.about),
      if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
      const SizedBox(height: 18),
      RescueReport([
        if (processor != null)
          RescueRecord('row', [
            'Processor',
            '${processor[0]}, ${processor[1]} threads',
          ]),
        if (memory != null)
          RescueRecord('row', ['Memory', '${memory[0]} are tested']),
        if (heat != null)
          RescueRecord('row', [
            'Heat',
            '${heat[0]} °C now, its limit is ${heat[1]} °C',
          ]),
      ]),
      for (final warning in about.of('warning'))
        Inset(top: 18, child: Note(warning[0])),
      for (final note in about.of('note'))
        Inset(top: 14, child: Text(note[0], style: context.text.bodySmall)),
      const Heading('How long?', top: 28),
      for (final (minutes, title, text) in _lengths)
        LineButton(
          title: title,
          subtitle: text,
          onTap: () => _start(module, minutes, title),
        ),
    ];
  }
}

class _Cut extends StatelessWidget {
  const _Cut(this.job, {this.onDone});

  final RescueJob job;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final records = job.records;
    final now = records.newest('now');
    final last = now == null ? null : _Tick(now);
    final heat = last?.heat;
    final time = last == null ? 'the start' : _clock(last.second);
    final isBack = onDone != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageIntro(
          title: isBack
              ? 'The PC restarted during the test'
              : 'The PC does not answer any more',
          text: isBack
              ? 'It went off after $time${heat == null ? '' : ', at $heat °C'}. '
                    'That is the fault you were looking for.'
              : 'The last sign was after $time'
                    '${heat == null ? '' : ', at $heat °C'}. If the PC went '
                    'off or restarted, that is the fault you were looking for.',
        ),
        if (last != null && last.highest > 0) _Heat(records, isRunning: false),
        Inset(
          top: 22,
          child: Text(
            last != null && last.limit > 0 && last.highest >= last.limit - 5
                ? 'It was close to its limit of ${last.limit} °C, so heat is '
                      'the likely cause. Clean the fan and the vents, and '
                      'renew the thermal paste.'
                : 'Heat was not the cause as far as the sensor tells. Try '
                      'another power supply first, then test the memory '
                      'modules one at a time.',
            style: context.text.bodyLarge,
          ),
        ),
        if (onDone case final onDone?)
          Inset(
            top: 28,
            child: FilledButton(
              onPressed: onDone,
              child: const FitText('Done'),
            ),
          ),
      ],
    );
  }
}

class _Test extends StatelessWidget {
  const _Test(this.module, this.job, {required this.onDone});

  final RescueModule module;
  final RescueJob job;
  final VoidCallback onDone;

  Future<void> _stop(BuildContext context) async {
    final rescue = AppScope.read(context).rescue;
    final sure = await confirm(
      context,
      title: 'Stop the test?',
      text: 'It tells what it found until now.',
      action: 'Stop',
    );
    if (sure && context.mounted && rescue.isRunning(module)) {
      await onPc(context, rescue.stop(module));
    }
  }

  (String, String?) _heading(int length, _Tick? now) {
    final result = job.records.newest('result');
    if (job.isRunning) {
      return (
        'Testing',
        '${_clock(now?.second ?? 0)} of ${_lengthWords(length)}',
      );
    }
    if (result != null) {
      return switch (job.records.of('finding').length) {
        0 => (result[1], result[2]),
        1 => ('One problem found', null),
        final found => ('$found problems found', null),
      };
    }
    return (
      'The test did not work',
      job.records.newest('error')?[0] ??
          'It ended in the middle. Start it again.',
    );
  }

  static RescueRecord _speed(String name, int percent) => percent < 80
      ? RescueRecord('care', [name, '$percent% of its best, it slows down'])
      : RescueRecord('row', [name, '$percent% of its best']);

  RescueRecord _faults() {
    final faults = job.records.newest('faults');
    final wrong = (faults?.number(0) ?? 0) > 0;
    final broken = (faults?.number(1) ?? 0) > 0;
    return switch ((wrong, broken)) {
      (false, false) => const RescueRecord('row', ['Faults', 'none']),
      (true, false) => const RescueRecord('fail', [
        'Faults',
        'the processor calculated wrong',
      ]),
      (false, true) => const RescueRecord('fail', [
        'Faults',
        'the memory lost its content',
      ]),
      (true, true) => const RescueRecord('fail', [
        'Faults',
        'processor and memory',
      ]),
    };
  }

  List<RescueRecord> _facts(_Tick? now, RescueRecord? mode) => [
    if (now != null && job.isRunning) ...[
      _speed('Speed', now.speed),
      if (now.clock > 0)
        RescueRecord('row', [
          'Clock',
          '${(now.clock / 1000).toStringAsFixed(1)} GHz',
        ]),
      if (now.fan.isNotEmpty)
        RescueRecord('row', ['Fan', '${now.fan} turns per minute']),
      _faults(),
    ] else if (now != null) ...[
      RescueRecord('row', ['Tested', '${_clock(now.second)} minutes']),
      _speed(
        'Slowest',
        job.records
            .of('point')
            .fold(100, (least, point) => min(least, point.number(2))),
      ),
    ],
    if (mode != null) ...[
      RescueRecord('row', ['Processor', mode[1]]),
      RescueRecord('row', ['Memory', mode[3]]),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final records = job.records;
    final mode = records.newest('mode');
    final newest = records.newest('now');
    final now = newest == null ? null : _Tick(newest);
    final (title, text) = _heading(mode?.number(0) ?? 0, now);
    return PageScroll(
      children: [
        PageIntro(title: title, text: text),
        for (final finding in records.of('finding')) _Finding(finding),
        if (now != null && now.highest > 0)
          _Heat(records, isRunning: job.isRunning)
        else if (job.isRunning)
          if (testedPart(job) case final part?) CopyBar(part, label: 'Tested'),
        const SizedBox(height: 18),
        RescueReport(_facts(now, mode)),
        for (final note in records.of('note'))
          Inset(top: 14, child: Text(note[0], style: context.text.bodySmall)),
        if (job.isRunning) ...[
          Inset(
            top: 20,
            child: Text(
              'If the PC switches off or restarts now, that is the fault: heat '
              'or a weak power supply. This page remembers the last values.',
              style: context.text.bodySmall,
            ),
          ),
          Inset(
            top: 20,
            child: OutlinedButton(
              onPressed: () => _stop(context),
              child: const FitText('Stop'),
            ),
          ),
        ] else
          Inset(
            top: 28,
            child: FilledButton(
              onPressed: () {
                AppScope.read(context).rescue.putAway(module);
                onDone();
              },
              child: const FitText('Done'),
            ),
          ),
      ],
    );
  }
}

class _Finding extends StatelessWidget {
  const _Finding(this.finding);

  final RescueRecord finding;

  @override
  Widget build(BuildContext context) => Inset(
    top: 20,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            Lucide.circleAlert,
            size: 20,
            color: finding[0] == 'fail'
                ? context.palette.bad
                : context.palette.warn,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(finding[1], style: context.text.bodyLarge),
              const SizedBox(height: 4),
              Text(finding[2], style: context.text.bodySmall),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Heat extends StatelessWidget {
  const _Heat(this.records, {required this.isRunning});

  final List<RescueRecord> records;
  final bool isRunning;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final now = _Tick(records.newest('now')!);
    final length = records.newest('mode')?.number(0) ?? now.second;
    final shown = isRunning ? now.heat : now.highest;
    final isAtLimit = now.limit > 0 && (shown ?? 0) >= now.limit;
    final quiet = context.text.bodySmall!;
    return Inset(
      top: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${shown ?? '–'}',
                textScaler: TextScaler.noScaling,
                style: context.text.headlineLarge!.copyWith(
                  fontFamily: 'Geist Mono',
                  fontSize: 42,
                  height: 1,
                  letterSpacing: 0,
                  fontWeight: FontWeight.w500,
                  color: isAtLimit ? palette.warn : palette.ink,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '°C',
                style: context.text.titleMedium!.copyWith(color: palette.mute),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  isRunning ? 'Highest ${now.highest} °C' : 'Highest heat',
                  textAlign: TextAlign.end,
                  style: context.text.bodyMedium!.copyWith(color: palette.mute),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Semantics(
            label:
                'Heat over time, highest ${now.highest} °C, limit '
                '${now.limit} °C',
            child: SizedBox(
              height: 150,
              child: CustomPaint(
                painter: _CurvePainter(
                  [
                    for (final point in records.of('point'))
                      if (int.tryParse(point[1]) case final heat?)
                        (point.number(0), heat),
                    if (now.heat case final heat?) (now.second, heat),
                  ],
                  length: max(length, 1),
                  limit: now.limit,
                  highest: now.highest,
                  isRunning: isRunning,
                  palette: palette,
                  words: quiet.copyWith(color: palette.bad),
                  scaler: MediaQuery.textScalerOf(context),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('Start', style: quiet),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _lengthWords(length),
                  textAlign: TextAlign.end,
                  style: quiet,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(
    this.points, {
    required this.length,
    required this.limit,
    required this.highest,
    required this.isRunning,
    required this.palette,
    required this.words,
    required this.scaler,
  });

  static const _coolest = 20;
  static const _aboveTheLimit = 10;

  final List<(int, int)> points;
  final int length;
  final int limit;
  final int highest;
  final bool isRunning;
  final Palette palette;
  final TextStyle words;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    final top = max(limit, highest) + _aboveTheLimit;
    double down(int heat) =>
        size.height * (1 - (max(heat, _coolest) - _coolest) / (top - _coolest));
    Offset place((int, int) point) =>
        Offset(point.$1 / length * size.width, down(point.$2));
    void level(double y, Color color) => canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()..color = color,
    );

    level(size.height, palette.line);
    if (limit > 0) {
      level(down(limit), palette.bad.withValues(alpha: 0.6));
      final label = TextPainter(
        text: TextSpan(text: 'Limit $limit °C', style: words),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout(maxWidth: size.width);
      label.paint(canvas, Offset(0, down(limit) - label.height - 2));
      label.dispose();
    }
    if (points.isEmpty) return;
    final curve = Path()
      ..addPolygon([for (final point in points) place(point)], false);
    canvas.drawPath(
      curve,
      Paint()
        ..color = palette.ink
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2,
    );
    if (isRunning) {
      canvas.drawCircle(place(points.last), 4, Paint()..color = palette.ink);
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) => true;
}
