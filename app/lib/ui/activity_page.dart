import 'package:flutter/material.dart';

import '../app_state.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'tool_text.dart';
import 'widgets.dart';

/// Every tool call, whoever made it.
class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final activity = state.activity;
    return PageFrame(
      page: AppPage.activity,
      child: activity.isEmpty
          ? Missing(
              title: 'Nothing done yet',
              text:
                  'Everything done on the PC appears here: by you'
                  '${state.platform.offersMcpServer ? ', by the assistant and by Claude Code over MCP' : ' and by the assistant'}'
                  '. Live keyboard and mouse input is not listed.',
            )
          : Builder(
              builder: (context) => ListView.builder(
                physics: onlyWhenLonger,
                padding: context.edges(vertical: 8),
                itemCount: activity.length,
                itemBuilder: (context, index) => Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: _ActivityLine(
                      key: ValueKey(activity[index].id),
                      entry: activity[index],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

String sourceOf(ActivityEntry entry) => switch (entry.source) {
  'operator' => 'You',
  'assistant' => 'Assistant',
  'mcp' => 'MCP client',
  'app' => 'This app',
  final other => other,
};

String titleOf(ActivityEntry entry) {
  if (entry.arguments case {'command': final String command}) {
    // The first line of an action's script names it.
    return command.trim().split('\n').first.replaceFirst(RegExp('^# '), '');
  }
  final step = describeStep(
    entry.tool,
    entry.arguments,
    isRunning: entry.state == ActivityState.running,
  );
  return '${step.words} ${step.object}'.trim();
}

/// How a call ended, or that it has not yet.
class ActivityMark extends StatelessWidget {
  const ActivityMark(this.state, {super.key});

  final ActivityState state;

  @override
  Widget build(BuildContext context) {
    final size = context.isTouch ? 22.0 : 17.0;
    return ExcludeSemantics(
      child: switch (state) {
        ActivityState.running => Busy(size: size),
        ActivityState.done => Icon(Lucide.circleCheck, size: size),
        ActivityState.failed => Icon(
          Lucide.circleX,
          size: size,
          color: context.palette.bad,
        ),
        ActivityState.stopped => Icon(Lucide.circleStop, size: size),
      },
    );
  }
}

class _ActivityLine extends StatefulWidget {
  const _ActivityLine({super.key, required this.entry});

  final ActivityEntry entry;

  @override
  State<_ActivityLine> createState() => _ActivityLineState();
}

class _ActivityLineState extends State<_ActivityLine> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    return Semantics(
      expanded: _isOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LineButton(
            leading: ActivityMark(entry.state),
            title: titleOf(entry),
            subtitle: [
              sourceOf(entry),
              formatTime(entry.started),
              switch (entry.state) {
                ActivityState.running => 'running',
                ActivityState.done => formatDuration(entry.duration),
                ActivityState.failed => 'failed',
                ActivityState.stopped => 'stopped',
              },
            ].join(', '),
            trailing: _isOpen ? Lucide.chevronDown : Lucide.chevronRight,
            onTap: () => setState(() => _isOpen = !_isOpen),
          ),
          Unfold(
            isOpen: _isOpen,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                context.gutter + (context.isTouch ? 38 : 29),
                2,
                context.gutter,
                14,
              ),
              child: ToolDetails(entry.tool, entry.arguments, entry.result),
            ),
          ),
        ],
      ),
    );
  }
}

/// Everything about a call: the tool, its arguments and its result.
class ToolDetails extends StatelessWidget {
  const ToolDetails(this.tool, this.arguments, this.result, {super.key});

  final String tool;
  final Map<String, Object?> arguments;
  final String result;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    constraints: const BoxConstraints(maxHeight: 320),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: context.palette.fill,
      borderRadius: BorderRadius.circular(14),
      border: context.palette.outline,
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectableText(
            [
              tool,
              if (arguments.isNotEmpty) describeArguments(arguments),
            ].join('\n'),
            style: monospace.copyWith(
              fontSize: 12.5,
              color: context.palette.mute,
            ),
          ),
          if (result.isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText(
              result.trimRight(),
              style: monospace.copyWith(
                fontSize: 12.5,
                color: context.palette.ink,
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
