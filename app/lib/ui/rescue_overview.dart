import 'package:flutter/material.dart';

import '../app_state.dart';
import '../rescue/rescue.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_parts.dart';
import 'scope.dart';
import 'widgets.dart';

void openRescue(BuildContext context, RescueModule module) {
  AppScope.read(context).rescue.show(module);
  context.pages.open(module.page);
}

class RescueIntro extends StatelessWidget {
  const RescueIntro({super.key});

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    if (rescue.score case final score?
        when !rescue.isLooking || (score.number ?? 100) < 90) {
      return PageIntro(
        title: score.text,
        text: score.advice.isEmpty ? null : score.advice,
      );
    }
    final worst = rescue.worst;
    return PageIntro(
      title: worst != null
          ? worst.text
          : rescue.isLooking
          ? 'Checking this PC'
          : 'No problems found',
      text: worst != null
          ? (worst.advice.isEmpty ? null : worst.advice)
          : rescue.isLooking
          ? 'The results appear here by themselves.'
          : 'The quick checks of this PC found nothing wrong.',
    );
  }
}

class RescueTools extends StatelessWidget {
  const RescueTools({super.key});

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Rescue'),
        for (final module in rescue.tools)
          LineButton(
            icon: rescueIcon(module),
            title: module.name,
            subtitle: switch (rescueProgress(rescue, module)) {
              final progress? => '${module.busy}, ${progress.toLowerCase()}',
              null
                  when module.kind == RescueKind.stress &&
                      rescue.cutTest != null =>
                'The PC restarted during the test',
              null => rescue.summary(module)?.text ?? module.hint,
            },
            onTap: () => openRescue(context, module),
          ),
      ],
    );
  }
}

class RescueChecks extends StatelessWidget {
  const RescueChecks({super.key});

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Checks'),
        for (final module in rescue.checks)
          LineButton(
            leading: RescueMark(module),
            title: module.name,
            subtitle:
                rescue.summary(module)?.text ??
                (rescue.isRunning(module)
                    ? module.busy
                    : module.idle.isEmpty
                    ? 'No result yet'
                    : module.idle),
            onTap: () => openRescue(context, module),
          ),
      ],
    );
  }
}

class RescueEnd extends StatelessWidget {
  const RescueEnd({super.key});

  Future<void> _leave(BuildContext context, {required bool restart}) async {
    final state = AppScope.read(context);
    if (_busyWith(state) != null) return;
    final sure = await confirm(
      context,
      title: restart ? 'Restart the PC?' : 'Switch off the PC?',
      text:
          'The rescue system ends. The PC then starts from its own disk again.',
      action: restart ? 'Restart' : 'Switch off',
    );
    if (!sure || !context.mounted || _busyWith(state) != null) return;
    await onPc(context, state.leaveRescue(restart: restart));
  }

  static String? _busyWith(AppState state) {
    return switch (state.rescue.writing?.kind) {
      RescueKind.files => 'Not during a copy',
      RescueKind.clone => 'Not while a disk is cloned',
      RescueKind.recover => 'Not during a recovery',
      RescueKind.repair => 'Not during a repair',
      RescueKind.stress => 'Not during the stress test',
      RescueKind.erase => 'Not while a disk is erased',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final busy = _busyWith(AppScope.of(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('This PC'),
        for (final (icon, title, restart) in [
          (Lucide.refreshCw, 'Restart', true),
          (Lucide.power, 'Switch off', false),
        ])
          LineButton(
            icon: icon,
            title: title,
            subtitle: busy,
            isMuted: busy != null,
            trailing: null,
            onTap: busy != null
                ? null
                : () => _leave(context, restart: restart),
          ),
      ],
    );
  }
}
