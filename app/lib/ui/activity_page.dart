import 'package:flutter/material.dart';

import '../app_state.dart';
import 'common.dart';
import 'theme.dart';
import 'tool_text.dart';

/// Every tool call, whoever made it.
class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key});

  @override
  Widget build(BuildContext context) => const ActivityList();
}

class ActivityList extends StatelessWidget {
  const ActivityList({super.key});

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
      );
    }
    return ListView.separated(
      itemCount: activity.length,
      separatorBuilder: (_, _) => const Divider(),
      itemBuilder: (context, index) => _ActivityRow(
        key: ValueKey(activity[index].id),
        entry: activity[index],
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
    return InkWell(
      onTap: () => setState(() => _open = !_open),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${formatTime(entry.started)}  $source',
                    style: context.text.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DefaultTextStyle.merge(
                  style: context.text.bodySmall,
                  child: StateLabel(state, color),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: entry.tool,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: '  ${summarize(entry.tool, entry.arguments)}',
                    style: monospace,
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (_open) ToolDetails(entry.arguments, entry.result),
          ],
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
    margin: const EdgeInsets.only(top: 6),
    padding: const EdgeInsets.all(10),
    color: context.colors.surfaceContainer,
    constraints: const BoxConstraints(maxHeight: 320),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (arguments.isNotEmpty)
            SelectableText(
              describeArguments(arguments),
              style: monospace.copyWith(color: context.colors.onSurfaceVariant),
            ),
          if (arguments.isNotEmpty && result.isNotEmpty)
            const SizedBox(height: 8),
          if (result.isNotEmpty)
            SelectableText(result.trimRight(), style: monospace),
        ],
      ),
    ),
  );
}
