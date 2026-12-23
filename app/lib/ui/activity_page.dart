import 'package:flutter/material.dart';

import '../app_state.dart';
import 'common.dart';
import 'edges.dart';
import 'theme.dart';
import 'tool_text.dart';

/// Every tool call, whoever made it.
class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const PageFrame(child: ActivityList(title: 'Activity'));
}

class ActivityList extends StatelessWidget {
  const ActivityList({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final activity = AppScope.of(context).activity;
    if (activity.isEmpty) {
      final others = AppScope.of(context).platform.offersMcpServer
          ? 'by you, by the assistant and by Claude Code over MCP'
          : 'by you and by the assistant';
      return Missing(
        'Everything done on the client appears here: $others. Live keyboard '
        'and mouse input is not listed.',
        icon: Icons.history,
      );
    }
    return ListView.separated(
      physics: onlyWhenLonger,
      padding: context.edges(horizontal: 0, vertical: Space.s),
      itemCount: activity.length + 1,
      separatorBuilder: (_, index) => index == 0
          ? const SizedBox.shrink()
          : const Divider(indent: 52, endIndent: Space.l),
      itemBuilder: (context, index) => index == 0
          ? PageTitle(title)
          : _ActivityRow(
              key: ValueKey(activity[index - 1].id),
              entry: activity[index - 1],
            ),
    );
  }
}

class _ActivityRow extends StatefulWidget {
  const _ActivityRow({super.key, required this.entry});

  final ActivityEntry entry;

  @override
  State<_ActivityRow> createState() => _ActivityRowState();
}

class _ActivityRowState extends State<_ActivityRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final source = switch (entry.source) {
      'operator' => 'You',
      'assistant' => 'Assistant',
      'mcp' => 'MCP client',
      final other => other,
    };
    final (state, color) = switch (entry.state) {
      ActivityState.running => ('running', context.states.busy),
      ActivityState.done => (_duration(entry.duration), context.states.good),
      ActivityState.failed => ('failed', context.states.bad),
      ActivityState.stopped => ('stopped', context.states.off),
    };
    final summary = summarize(entry.tool, entry.arguments);
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        expanded: _open,
        child: InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.l,
              vertical: Space.m,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: SizedBox.square(
                    dimension: 24,
                    child: Center(
                      child: entry.state == ActivityState.running
                          ? Busy(color: color)
                          : Icon(
                              switch (entry.state) {
                                ActivityState.done => Icons.check_circle,
                                ActivityState.failed => Icons.error,
                                _ => Icons.stop_circle_outlined,
                              },
                              size: 20,
                              color: color,
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: Space.m,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(entry.tool, style: context.text.titleSmall),
                          Text(
                            '$source, $state',
                            style: context.text.bodySmall!.copyWith(
                              color: entry.state == ActivityState.failed
                                  ? color
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: monospace.copyWith(
                                color: context.colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: Space.s),
                          Text(
                            formatTime(entry.started),
                            style: context.text.bodySmall!.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Unfold(
                        isOpen: _open,
                        child: ToolDetails(entry.arguments, entry.result),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _duration(Duration duration) => duration.inSeconds < 1
      ? '${duration.inMilliseconds} ms'
      : '${(duration.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

/// Arguments and result of a call.
class ToolDetails extends StatelessWidget {
  const ToolDetails(this.arguments, this.result, {super.key});

  final Map<String, Object?> arguments;
  final String result;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: Space.s),
    constraints: const BoxConstraints(maxHeight: 320),
    decoration: BoxDecoration(
      color: context.colors.surfaceContainerHigh,
      borderRadius: const BorderRadius.all(Corner.key),
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (arguments.isNotEmpty)
            SelectableText(
              describeArguments(arguments),
              style: monospace.copyWith(color: context.colors.onSurfaceVariant),
            ),
          if (arguments.isNotEmpty && result.isNotEmpty)
            const SizedBox(height: Space.s),
          if (result.isNotEmpty)
            SelectableText(
              result.trimRight(),
              style: monospace.copyWith(color: context.colors.onSurface),
            ),
        ],
      ),
    ),
  );
}
