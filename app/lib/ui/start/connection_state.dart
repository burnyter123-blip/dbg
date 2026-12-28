import 'package:flutter/material.dart';

import '../../app_state.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../tool_text.dart';
import '../widgets.dart';

class ConnectionLine extends StatelessWidget {
  const ConnectionLine({
    super.key,
    this.name,
    this.style,
    this.isCentered = false,
  });

  final String Function(AgentInfo agent)? name;
  final TextStyle? style;
  final bool isCentered;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final palette = context.palette;
    final style = this.style ?? context.text.labelSmall!;
    final agent = state.agent;
    final (text, color) = switch (state.phase) {
      LinkPhase.disconnected => ('No device', palette.faint),
      LinkPhase.connecting => ('Connecting', palette.warn),
      LinkPhase.connected when agent != null => (
        name?.call(agent) ?? agent.name,
        palette.good,
      ),
      LinkPhase.connected when state.agentIsConnecting => (
        'Connecting to agent',
        palette.warn,
      ),
      LinkPhase.connected => ('No agent', palette.faint),
    };
    return Row(
      mainAxisSize: isCentered ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Dot(color),
        const SizedBox(width: 7),
        Flexible(
          child: context.hasLargeText
              ? FitText(text, style: style)
              : Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
        ),
      ],
    );
  }
}

class StopPill extends StatelessWidget {
  const StopPill({super.key, this.isChat = false, this.isWide = false});

  final bool isChat;

  final bool isWide;

  static String _label(
    AppState state,
    List<ActivityEntry> running, {
    required bool isShort,
  }) {
    if (running.isEmpty) return 'The assistant is working';
    if (running.length > 1) return '${running.length} running';
    final step = describeStep(
      running.single.tool,
      running.single.arguments,
      isRunning: true,
    );
    return isShort ? step.words : '${step.words} ${step.object}'.trim();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state.conversation,
      builder: (context, _) {
        final running = state.running.toList();
        final isAssistantBusy = state.conversation.isRunning;
        final isOnlyAssistant = running.every(
          (entry) => entry.source == 'assistant',
        );
        if (running.isEmpty && !isAssistantBusy ||
            isChat && isAssistantBusy && isOnlyAssistant) {
          return const SizedBox.shrink();
        }
        final palette = context.palette;
        final stop = running.length > 1
            ? 'Stop all (${running.length})'
            : 'Stop';
        final isTouch = context.isTouch;
        return Semantics(
          button: true,
          child: Container(
            constraints: BoxConstraints(minHeight: isTouch ? touchTarget : 36),
            decoration: ShapeDecoration(
              color: palette.card,
              shadows: palette.shadow,
              shape: StadiumBorder(side: palette.outlineSide),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: () {
                  context.thud();
                  state.stopEverything();
                },
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: isTouch ? 18 : 12),
                  child: Row(
                    mainAxisSize: isWide ? MainAxisSize.max : MainAxisSize.min,
                    children: [
                      Flexible(
                        fit: isWide ? FlexFit.tight : FlexFit.loose,
                        child: context.hasLargeText
                            ? FitText(
                                _label(state, running, isShort: true),
                                style: context.text.labelSmall,
                              )
                            : Text(
                                _label(state, running, isShort: false),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.labelSmall,
                              ),
                      ),
                      const SizedBox(width: 12),
                      Icon(Lucide.square, size: 13, color: palette.bad),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 150),
                        child: FitText(
                          stop,
                          style: context.text.labelMedium!.copyWith(
                            color: palette.bad,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class SimulatedBar extends StatelessWidget {
  const SimulatedBar({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppScope.of(context).isSimulated) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: context.palette.warnFill,
      padding: EdgeInsets.symmetric(horizontal: context.gutter, vertical: 5),
      child: Text(
        'Simulated device. Commands and file changes are real on this '
        '${context.host}.',
        textAlign: TextAlign.center,
        style: context.text.labelSmall!.copyWith(
          fontWeight: FontWeight.w500,
          color: context.palette.warn,
        ),
      ),
    );
  }
}
