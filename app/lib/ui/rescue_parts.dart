import 'package:flutter/material.dart';

import '../rescue/rescue.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The rescue system names its icons. Those of the checks are not shown.
IconData rescueIcon(RescueModule module) => switch (module.icon) {
  'folder' => Lucide.folder,
  'grid2x2' => Lucide.grid2x2,
  'life-buoy' => Lucide.lifeBuoy,
  _ => Lucide.listChecks,
};

extension RescuePages on RescueModule {
  AppPage get page => switch (kind) {
    RescueKind.check || RescueKind.page => AppPage.rescueCheck,
    RescueKind.files => AppPage.rescueFiles,
    RescueKind.repair => AppPage.rescueRepair,
  };

  /// Whether [shown] is the page of this module.
  bool isOpen(AppPage shown, Rescue rescue) =>
      shown == page && (page != AppPage.rescueCheck || rescue.open?.id == id);
}

/// How far a copy or a repair is, for the line that leads to it.
String? rescueProgress(Rescue rescue, RescueModule module) {
  final job = rescue.job(module);
  if (job == null || !job.isRunning) return null;
  if (module.kind != RescueKind.files) return 'Runs';
  final part = copiedPart(job);
  return part == null ? 'Runs' : '${(part * 100).floor()}%';
}

/// From 0 to 1. Null while the files are being counted.
double? copiedPart(RescueJob job) {
  final total = job.records.newest('total')?.number(0);
  if (total == null) return null;
  final done = job.records.newest('done')?.number(0) ?? 0;
  return total == 0 ? 0 : (done / total).clamp(0, 1);
}

/// The state of a check: what it found, that it runs, or that it never did.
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

/// Around every page of the rescue system: without it there is only a few
/// words. What runs on the PC goes on meanwhile.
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
    return PageFrame(
      page: page,
      action: action,
      bar: bar,
      bottom: bottom,
      child: Builder(builder: builder),
    );
  }
}

/// Why the tools of the rescue system are not there although it runs.
String? rescueProblem(Rescue rescue) => switch (rescue.phase) {
  RescuePhase.outdated =>
    'The rescue system on the SD card is older than this app, so its tools '
        'are only on the screen of the PC. Update the card with the web '
        'flasher: choose “Only the SD card”.',
  RescuePhase.failed => rescue.problem,
  _ => null,
};

/// What a check has found, line by line.
class RescueReport extends StatelessWidget {
  const RescueReport(this.records, {super.key});

  final List<RescueRecord> records;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, record) in records.indexed)
        ?_line(context, record, isFirst: index <= 1),
    ],
  );

  Widget? _line(
    BuildContext context,
    RescueRecord record, {
    required bool isFirst,
  }) {
    final palette = context.palette;
    return switch (record.kind) {
      'part' => Inset(
        top: isFirst ? 0 : 26,
        bottom: 4,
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
      'row' || 'good' => Fact(record[0], record[1]),
      'care' => Fact(record[0], record[1], color: palette.warn),
      'fail' => Fact(record[0], record[1], color: palette.bad),
      'line' => ConsoleLine(record[0]),
      'hint' => Inset(
        top: 16,
        child: Text(record[0], style: context.text.bodySmall),
      ),
      _ => null,
    };
  }
}

/// What a program wrote.
class ConsoleLine extends StatelessWidget {
  const ConsoleLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Inset(
    top: 3,
    child: Text(text, style: monospace.copyWith(color: context.palette.mute)),
  );
}

/// What will be done, or what has been done so far.
class NumberedSteps extends StatelessWidget {
  const NumberedSteps(this.steps, {super.key, this.done = 0, this.current});

  final List<String> steps;

  /// How many of them are over.
  final int done;

  /// In place of the number of the first that is not over.
  final Widget? current;

  @override
  Widget build(BuildContext context) => Column(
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
                child: index < done
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: Icon(
                          Lucide.check,
                          size: 20,
                          color: context.palette.good,
                          semanticLabel: 'Done',
                        ),
                      )
                    : index == done && current != null
                    ? Align(alignment: Alignment.centerLeft, child: current)
                    : Text(
                        '${index + 1}',
                        style: context.text.bodyLarge!.copyWith(
                          color: context.palette.mute,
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

/// Runs [action] on the PC and shows what went wrong.
Future<void> onPc(BuildContext context, Future<void> action) {
  context.thud();
  return guarded(context, action);
}
