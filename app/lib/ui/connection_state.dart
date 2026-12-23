import 'package:flutter/material.dart';

import '../app_state.dart';
import 'icons.dart';
import 'scope.dart';
import 'theme.dart';
import 'tool_text.dart';
import 'widgets.dart';

/// The rights of the agent, which decide what a mistake can break.
class RightsLabel extends StatelessWidget {
  const RightsLabel(this.agent, {super.key});

  final AgentInfo agent;

  @override
  Widget build(BuildContext context) {
    final rights = agent.rights[0].toUpperCase() + agent.rights.substring(1);
    if (!agent.elevated) {
      return FitText(rights, style: context.text.labelSmall);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: context.palette.warnFill,
        borderRadius: BorderRadius.circular(6),
      ),
      child: FitText(
        rights,
        style: context.text.labelSmall!.copyWith(
          fontSize: 12.5,
          fontWeight: const FontWeight(550),
          color: context.palette.warn,
        ),
      ),
    );
  }
}

/// The state of the connection in one line: the dot, what is connected and with
/// which rights. On every page.
class ConnectionLine extends StatelessWidget {
  const ConnectionLine({
    super.key,
    this.name,
    this.style,
    this.isCentered = false,
  });

  /// Instead of the name of the PC, where that is the title already.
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
    final rights = agent == null ? null : RightsLabel(agent);
    Widget line(List<Widget> after) => Row(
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
        ...after,
      ],
    );
    if (rights == null) return line(const []);
    if (context.hasLargeText) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: isCentered
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [line(const []), rights],
      );
    }
    // The rights matter more than the name, so the name gives way.
    return LayoutBuilder(
      builder: (context, size) => line([
        const SizedBox(width: 7),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: size.maxWidth * 0.72),
          child: rights,
        ),
      ]),
    );
  }
}

/// Stops every running call, Claude and other clients included. Only there while
/// something runs.
class StopPill extends StatelessWidget {
  const StopPill({super.key, this.isChat = false, this.isWide = false});

  /// Next to the chat, which has a button of its own for what Claude does.
  final bool isChat;

  /// Takes the whole width.
  final bool isWide;

  static String _label(
    AppState state,
    List<ActivityEntry> running, {
    required bool isShort,
  }) {
    if (running.isEmpty) return 'Claude is working';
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
        final isClaudeBusy = state.conversation.isRunning;
        final isOnlyClaude = running.every(
          (entry) => entry.source == 'assistant',
        );
        if (running.isEmpty && !isClaudeBusy ||
            isChat && isClaudeBusy && isOnlyClaude) {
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
              shape: StadiumBorder(
                side: palette.hasOutlines
                    ? BorderSide(color: palette.line)
                    : BorderSide.none,
              ),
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

/// Cannot be missed while the simulator is in use.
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
        'Simulated device. Commands and file changes are real and happen on '
        'this ${context.host}.',
        textAlign: TextAlign.center,
        style: context.text.labelSmall!.copyWith(
          fontWeight: FontWeight.w500,
          color: context.palette.warn,
        ),
      ),
    );
  }
}
