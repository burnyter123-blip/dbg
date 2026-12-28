import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../format.dart';
import '../frame.dart';
import '../icons.dart';
import '../logos.dart';
import '../navigation.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';

IconData rescueIcon(RescueModule module) => switch (module.icon) {
  'folder' => Lucide.folder,
  'copy' => Lucide.copy,
  'file-search' => Lucide.fileSearch,
  'grid2x2' => logos['windows']!,
  'life-buoy' => Lucide.lifeBuoy,
  'lock' => Lucide.lock,
  'flame' => Lucide.flame,
  'eraser' => Lucide.eraser,
  _ => Lucide.listChecks,
};

IconData? partIcon(String name) => switch (name) {
  'cpu' => Lucide.cpu,
  'memory-stick' => Lucide.memoryStick,
  'circuit-board' => Lucide.circuitBoard,
  'battery-medium' => Lucide.batteryMedium,
  'monitor' => Lucide.monitor,
  'network' => Lucide.network,
  'usb' => Lucide.usb,
  'hard-drive' => Lucide.hardDrive,
  'thermometer' => Lucide.thermometer,
  'gauge' => Lucide.gauge,
  'file' => Lucide.file,
  _ => null,
};

extension RescueKindPage on RescueKind {
  AppPage get page => switch (this) {
    RescueKind.score ||
    RescueKind.check ||
    RescueKind.page => AppPage.rescueCheck,
    RescueKind.files => AppPage.rescueFiles,
    RescueKind.clone => AppPage.rescueClone,
    RescueKind.recover => AppPage.rescueRecover,
    RescueKind.repair => AppPage.rescueRepair,
    RescueKind.password => AppPage.rescuePassword,
    RescueKind.stress => AppPage.rescueStress,
    RescueKind.erase => AppPage.rescueErase,
  };
}

extension RescuePages on RescueModule {
  AppPage get page => kind.page;

  bool isOpen(AppPage shown, Rescue rescue) =>
      shown == page && (page != AppPage.rescueCheck || rescue.open?.id == id);
}

String? rescueProgress(Rescue rescue, RescueModule module) {
  final job = rescue.job(module);
  if (job == null || !job.isRunning) return null;
  if (module.kind == RescueKind.repair) return 'Runs';
  final part = switch (module.kind) {
    RescueKind.stress => testedPart(job),
    RescueKind.erase => copiedPart(job) ?? searchedPart(job),
    _ => searchedPart(job) ?? copiedPart(job),
  };
  return part == null ? 'Runs' : '${(part * 100).floor()}%';
}

double? testedPart(RescueJob job) {
  final length = job.records.newest('mode')?.number(0) ?? 0;
  if (length == 0) return null;
  final tested = job.records.newest('now')?.number(0) ?? 0;
  return (tested / length).clamp(0, 1).toDouble();
}

double? searchedPart(RescueJob job) {
  final percent = double.tryParse(job.records.newest('progress')?[0] ?? '');
  return percent == null ? null : percent / 100;
}

double? copiedPart(RescueJob job) {
  final total = job.records.newest('total')?.number(0);
  if (total == null) return null;
  final last = job.records.lastWhere(
    (record) => record.kind == 'total' || record.kind == 'done',
  );
  if (last.kind == 'total') return 0;
  return total == 0 ? 1 : (last.number(0) / total).clamp(0, 1).toDouble();
}

class CopyBar extends StatelessWidget {
  const CopyBar(this.part, {super.key, this.label = 'Copied'});

  final double part;
  final String label;

  @override
  Widget build(BuildContext context) =>
      Inset(top: 24, child: ProgressBar(part, label: label));
}

class ProgressBar extends StatelessWidget {
  const ProgressBar(this.part, {super.key, required this.label});

  final double part;
  final String label;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(3),
    child: LinearProgressIndicator(
      value: part,
      minHeight: 6,
      color: context.palette.main,
      backgroundColor: context.palette.fill,
      semanticsLabel: label,
    ),
  );
}

String speedWords(RescueJob job) {
  final done = job.records.newest('done');
  if (done == null) return 'It begins.';
  final total = job.records.newest('total')!.number(0);
  final speed = done.number(1);
  return [
    '${formatSize(done.number(0))} of ${formatSize(total)}',
    if (speed > 0) ...[
      '${formatSize(speed)} per second',
      _timeLeft(done.number(2)),
    ],
  ].join(', ');
}

String copiedWords(RescueJob job, double part) {
  final done = job.records.newest('done')?.number(0) ?? 0;
  final total = job.records.newest('total')?.number(0) ?? 0;
  return '${formatDiskSize(done)} of ${formatDiskSize(total)}'
      '${leftWords(job, part)}';
}

String leftWords(RescueJob job, double part) {
  final took = job.elapsed.inSeconds;
  return part > 0.01 && took >= 5 ? ', ${_timeLeft(took / part - took)}' : '';
}

const lastFiles = 'The last files go to the target. Keep it plugged in.';

String filesInWords(int count) => count == 1 ? '1 file' : '$count files';

String _timeLeft(num seconds) => seconds < 60
    ? 'less than a minute left'
    : seconds < 5400
    ? 'about ${(seconds / 60).round()} min left'
    : 'about ${(seconds / 3600).toStringAsFixed(1)} hours left';

class BusyLine extends StatelessWidget {
  const BusyLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Inset(
    top: 20,
    child: Row(
      children: [
        const Busy(),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: context.text.bodyLarge)),
      ],
    ),
  );
}

class QuietLine extends StatelessWidget {
  const QuietLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Inset(
    top: 20,
    child: Text(
      text,
      style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
    ),
  );
}

class Hint extends StatelessWidget {
  const Hint(this.text, {super.key, this.top = 16});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Inset(
    top: top,
    child: Text(text, style: context.text.bodySmall),
  );
}

List<Widget> notesOf(Iterable<RescueRecord> records, {double top = 14}) => [
  for (final note in records.of('note')) Hint(note[0], top: top),
];

List<Widget> warningsOf(Iterable<RescueRecord> records, {double top = 18}) => [
  for (final warning in records.of('warning'))
    Inset(top: top, child: Note(warning[0])),
];

class MainButton extends StatelessWidget {
  const MainButton(
    this.label,
    this.onPressed, {
    super.key,
    this.top = 28,
    this.bottom = 0,
  });

  final String label;
  final VoidCallback? onPressed;
  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) => Inset(
    top: top,
    bottom: bottom,
    child: FilledButton(onPressed: onPressed, child: FitText(label)),
  );
}

class QuietButton extends StatelessWidget {
  const QuietButton(this.label, this.onPressed, {super.key, this.top = 14});

  final String label;
  final VoidCallback onPressed;
  final double top;

  @override
  Widget build(BuildContext context) => Inset(
    top: top,
    child: OutlinedButton(onPressed: onPressed, child: FitText(label)),
  );
}

class BottomButton extends StatelessWidget {
  const BottomButton(this.label, this.onPressed, {super.key});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: FilledButton(onPressed: onPressed, child: FitText(label)),
      ),
    ),
  );
}

class TickBox extends StatelessWidget {
  const TickBox({
    super.key,
    required this.label,
    required this.isOn,
    required this.onTap,
  });

  final String label;
  final bool isOn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      checked: isOn,
      label: label,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(
          isOn ? Lucide.squareCheck : Lucide.square,
          size: context.isTouch ? 22 : 18,
          color: onTap == null || !isOn
              ? context.palette.faint
              : context.palette.ink,
        ),
      ),
    ),
  );
}

class RescueMark extends StatelessWidget {
  const RescueMark(this.module, {super.key});

  final RescueModule module;

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final palette = context.palette;
    final size = context.isTouch ? 22.0 : 17.0;
    final summary = rescue.summary(module);
    if (rescue.isRunning(module)) return Busy(size: size);
    return ExcludeSemantics(
      child: switch (summary) {
        null => Icon(Lucide.circle, size: size, color: palette.faint),
        RescueSummary(isBad: true) => Icon(
          Lucide.circleAlert,
          size: size,
          color: palette.bad,
        ),
        RescueSummary(isWarning: true) => Icon(
          Lucide.circleAlert,
          size: size,
          color: palette.warn,
        ),
        _ => Icon(Lucide.circleCheck, size: size, color: palette.mute),
      },
    );
  }
}

class RescueFrame extends StatelessWidget {
  const RescueFrame({
    super.key,
    required this.page,
    this.action,
    this.bar,
    this.bottom,
    required this.builder,
  });

  final AppPage page;
  final Widget? action;
  final List<Widget>? bar;
  final Widget? bottom;
  final WidgetBuilder builder;

  static const _writingPages = {
    AppPage.rescueFiles,
    AppPage.rescueRecover,
    AppPage.rescueClone,
    AppPage.rescueRepair,
    AppPage.rescueStress,
    AppPage.rescueErase,
  };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.agent == null) return NoAgent(page: page);
    if (!state.rescue.isReady) {
      final isChecking = state.rescue.phase == RescuePhase.checking;
      return PageFrame(
        page: page,
        child: Missing(
          title: isChecking ? 'Asking the rescue system' : null,
          text: isChecking
              ? 'This can take a few seconds.'
              : rescueProblem(state.rescue) ??
                    'This PC does not run the rescue system.',
          isBusy: isChecking,
          actions: [
            if (state.rescue.phase == RescuePhase.failed)
              FilledButton(
                onPressed: state.rescue.look,
                child: const FitText('Try again'),
              ),
          ],
        ),
      );
    }
    final other = state.rescue.writing;
    if (other != null && _writingPages.contains(page) && other.page != page) {
      return PageFrame(
        page: page,
        child: Missing(
          title: 'Not now',
          text: '${other.name} is running. Wait for its end.',
          actions: [
            FilledButton(
              onPressed: () => context.pages.jump(other.page),
              child: FitText('Show ${other.name}'),
            ),
          ],
        ),
      );
    }
    return PageFrame(
      page: page,
      action: action,
      bar: bar,
      bottom: switch (state.rescue.loading) {
        final loading? => Column(
          mainAxisSize: MainAxisSize.min,
          children: [LoadingTools(loading), ?bottom],
        ),
        null => bottom,
      },
      child: Builder(builder: builder),
    );
  }
}

class LoadingTools extends StatelessWidget {
  const LoadingTools(this.loading, {super.key});

  final RescueLoading loading;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final percent = '${(loading.part * 100).floor()}%';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(16),
      constraints: const BoxConstraints(maxWidth: 560),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Loading ${loading.words}', style: context.text.bodyLarge),
          const SizedBox(height: 10),
          ProgressBar(loading.part, label: 'Loaded'),
          const SizedBox(height: 8),
          Text(
            loading.isWaiting
                ? 'Keep the dongle plugged in'
                : loading.seconds > 1
                ? '$percent, about ${loading.seconds} seconds left'
                : '$percent, almost done',
            style: context.text.bodyMedium!.copyWith(color: palette.mute),
          ),
        ],
      ),
    );
  }
}

String? rescueProblem(Rescue rescue) =>
    rescue.phase == RescuePhase.failed ? rescue.problem : null;

class ConsoleLine extends StatelessWidget {
  const ConsoleLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Inset(
    top: 3,
    child: Text(text, style: monospace.copyWith(color: context.palette.mute)),
  );
}

class NumberedSteps extends StatelessWidget {
  const NumberedSteps(this.steps, {super.key}) : job = null;

  NumberedSteps.of(RescueJob this.job, {super.key})
    : steps = job.records.texts('step');

  final List<String> steps;
  final RescueJob? job;

  @override
  Widget build(BuildContext context) {
    final job = this.job;
    final done = job == null
        ? 0
        : job.records.newest('ready') != null
        ? steps.length
        : steps.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, step) in steps.indexed)
          Inset(
            top: index == 0 ? 20 : 14,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 30 * MediaQuery.textScalerOf(context).scale(1),
                  child: job == null
                      ? Text(
                          '${index + 1}',
                          style: context.text.bodyLarge!.copyWith(
                            color: context.palette.mute,
                          ),
                        )
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: index < done
                              ? Icon(
                                  Lucide.check,
                                  size: 20,
                                  color: context.palette.good,
                                  semanticLabel: 'Done',
                                )
                              : job.isRunning
                              ? const Padding(
                                  padding: EdgeInsets.only(top: 3),
                                  child: Busy(),
                                )
                              : Icon(
                                  Lucide.circleX,
                                  size: 20,
                                  color: context.palette.bad,
                                  semanticLabel: 'Failed',
                                ),
                        ),
                ),
                Expanded(child: Text(step, style: context.text.bodyLarge)),
              ],
            ),
          ),
      ],
    );
  }
}

Future<void> onPc(BuildContext context, Future<void> action) {
  context.thud();
  return guarded(context, action);
}
