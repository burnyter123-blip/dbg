import 'dart:async';

import 'package:flutter/material.dart';

import '../rescue/rescue.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_displays.dart';
import 'rescue_parts.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// One check of the rescue system: what it found the last time, and a button to
/// run it again.
class RescueCheckPage extends StatelessWidget {
  const RescueCheckPage({super.key});

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final module = rescue.open;
    if (module == null) {
      return RescueFrame(
        page: AppPage.rescueCheck,
        builder: (_) => const SizedBox.shrink(),
      );
    }
    final job = rescue.job(module);
    final result = rescue.result(module);
    final isRunning = rescue.isRunning(module);
    void start() => onPc(context, rescue.start(module));
    // Without a result, the button is below the words that explain it.
    final canRepeat = !isRunning && result != null && module.button.isNotEmpty;
    return RescueFrame(
      page: AppPage.rescueCheck,
      action: canRepeat
          ? RoundButton(
              icon: Lucide.refreshCw,
              tooltip: module.button,
              onPressed: start,
            )
          : null,
      bar: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Semantics(
              header: true,
              child: Text(
                module.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.titleMedium,
              ),
            ),
          ),
        ),
        if (canRepeat)
          Pill(icon: Lucide.refreshCw, label: module.button, onPressed: start),
      ],
      builder: (context) => PageScroll(
        key: ValueKey(module.id),
        children: [
          if (isRunning && module.kind != RescueKind.score)
            _Running(module, job!),
          if (!isRunning && job != null && job.state != 'ended')
            Inset(
              bottom: 20,
              child: Note(
                job.state == 'stopped'
                    ? 'This was stopped before it had a result.'
                    : 'This ended without a result.',
                isProblem: job.state == 'failed',
              ),
            ),
          if (module.kind == RescueKind.score)
            const ScoreDetails()
          // A test that takes minutes shows how far it is.
          else if (isRunning && job!.records.newest('progress') != null)
            RescueReport(job.records, isRunning: true)
          else if (result != null)
            RescueReport(result.records)
          else if (isRunning)
            RescueReport(job!.records)
          else ...[
            if (module.about.isNotEmpty)
              Inset(
                child: Text(
                  module.about,
                  style: context.text.bodyLarge!.copyWith(
                    color: context.palette.mute,
                  ),
                ),
              ),
            Inset(
              top: 24,
              child: FilledButton(
                onPressed: start,
                child: FitText(module.button),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Running extends StatefulWidget {
  const _Running(this.module, this.job);

  final RescueModule module;
  final RescueJob job;

  @override
  State<_Running> createState() => _RunningState();
}

class _RunningState extends State<_Running> {
  late final _clock = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _clock;
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.read(context).rescue;
    return Inset(
      bottom: 20,
      child: Row(
        children: [
          const Busy(),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${widget.module.busy}, ${formatSeconds(widget.job.elapsed)}',
              style: context.text.bodyLarge,
            ),
          ),
          const SizedBox(width: 10),
          Pill(
            label: 'Stop',
            onPressed: () => onPc(context, rescue.stop(widget.module)),
          ),
        ],
      ),
    );
  }
}
