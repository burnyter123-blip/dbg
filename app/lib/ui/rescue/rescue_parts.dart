import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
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

extension RescuePages on RescueModule {
  AppPage get page => switch (kind) {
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
  Widget build(BuildContext context) => Inset(
    top: 24,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(
        value: part,
        minHeight: 6,
        color: context.palette.main,
        backgroundColor: context.palette.fill,
        semanticsLabel: label,
      ),
    ),
  );
}

String timeLeft(num seconds) => seconds < 60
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

class LookAgain extends StatelessWidget {
  const LookAgain({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Inset(
    top: 20,
    child: Align(
      alignment: Alignment.centerLeft,
      child: Pill(
        icon: Lucide.refreshCw,
        label: 'Look again',
        onPressed: onPressed,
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
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: loading.part,
              minHeight: 6,
              color: palette.main,
              backgroundColor: palette.fill,
              semanticsLabel: 'Loaded',
            ),
          ),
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
  const NumberedSteps(this.steps, {super.key, this.done = 0, this.current});

  final List<String> steps;

  final int done;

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

Future<void> onPc(BuildContext context, Future<void> action) {
  context.thud();
  return guarded(context, action);
}
