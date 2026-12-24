import 'package:flutter/material.dart';

import '../actions/action.dart';
import '../actions/library.dart';
import '../actions/runner.dart';
import '../app_state.dart';
import '../core/backend.dart';
import 'action_inputs.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// How far the running action is, in a few words, or null.
String? runningAction(AppState state) => switch (state.run) {
  final run? when run.isRunning => '${run.action.name}: ${progressOf(run)}',
  _ => null,
};

String progressOf(ActionRun run) => run.current?.phase == StepPhase.failed
    ? 'a step has failed'
    : run.needsOperator
    ? 'waits for you'
    : 'step ${run.finished + 1} of ${run.steps.length}';

/// Everything that can be run on the PC with one tap.
class ActionsPage extends StatefulWidget {
  const ActionsPage({super.key});

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage> {
  final _search = TextEditingController();
  bool _isBusy = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(PcAction action) {
    AppScope.read(context).showAction(action);
    context.pages.open(AppPage.action);
  }

  void _edit(String? id) {
    AppScope.read(context).editAction(id);
    context.pages.open(AppPage.editor);
  }

  void _add(BuildContext button) => showMenuOf(
    button,
    title: 'Add an action',
    entries: [
      MenuEntry('From a link', _addLink, icon: Lucide.link),
      MenuEntry('From a file', _addFile, icon: Lucide.file),
      MenuEntry('Write or paste one', () => _edit(null), icon: Lucide.pencil),
    ],
  );

  Future<void> _addFile() async {
    final library = AppScope.read(context).actions;
    final file = await AppScope.read(context).platform.pickFile();
    if (file == null) return;
    try {
      final path = await file.open();
      final action = library.importFile(path, name: file.name);
      if (mounted) _open(action);
    } on ActionFormatException catch (problem) {
      if (mounted) _explain({file.name: problem.message});
    } on BackendException catch (problem) {
      if (mounted) showMessage(context, problem.message);
    } finally {
      await file.close();
    }
  }

  Future<void> _addLink() async {
    final library = AppScope.read(context).actions;
    final link = await askText(
      context,
      title: 'Add from a link',
      note:
          'A file or a GitHub repository. Actions and DuckyScript for Flipper '
          'Zero or Rubber Ducky work.',
      action: 'Look',
      keyboard: TextInputType.url,
    );
    if (link == null || !mounted) return;
    setState(() => _isBusy = true);
    try {
      final files = await library.look(link);
      final chosen = files.length == 1 || !mounted
          ? files
          : await showSheet<List<RemoteFile>>(
              context,
              title: 'Choose actions',
              subtitle: '${files.length} files found',
              builder: (_) => _FileChoice(files),
            );
      if (chosen == null) return;
      final added = <PcAction>[];
      final problems = <String, String>{};
      for (final file in chosen) {
        try {
          added.add(
            library.import(
              await library.download(file.url),
              fileName: _nameFor(file),
            ),
          );
        } on ActionFormatException catch (problem) {
          problems[file.path] = problem.message;
        }
      }
      if (!mounted) return;
      if (problems.isNotEmpty) return _explain(problems);
      added.length == 1
          ? _open(added.single)
          : showMessage(context, '${added.length} actions added.');
    } on ActionFormatException catch (problem) {
      if (mounted) showMessage(context, problem.message);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Collections often call every file the same, and name its folder.
  static String _nameFor(RemoteFile file) {
    final parts = file.path.split('/');
    final isCommon = RegExp(
      r'^(payload|script|main|index)\.\w+$',
      caseSensitive: false,
    ).hasMatch(parts.last);
    return isCommon && parts.length > 1
        ? '${parts[parts.length - 2]}.txt'
        : parts.last;
  }

  void _explain(Map<String, String> problems) => showSheet<void>(
    context,
    title: problems.length == 1
        ? 'This file was not added'
        : '${problems.length} files were not added',
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: name, value: problem) in problems.entries)
          Inset(
            top: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: context.text.titleSmall),
                Text(problem, style: context.text.bodyMedium),
              ],
            ),
          ),
        const SizedBox(height: 12),
      ],
    ),
  );

  Widget _line(PcAction action) => LineButton(
    title: action.name,
    subtitle: action.description,
    onTap: () => _open(action),
  );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final library = state.actions;
    final words = _search.text.trim().toLowerCase();
    bool isFound(PcAction action) =>
        '${action.name} ${action.description}'.toLowerCase().contains(words);
    bool fits(PcAction action) =>
        action.system == null ||
        state.system == null ||
        action.system == state.system;
    final own = library.own.where(isFound);
    final builtIn = library.builtIn.where(isFound);
    final others = [...own, ...builtIn].where((action) => !fits(action));
    final add = _isBusy
        ? const SizedBox.square(
            dimension: touchTarget,
            child: Center(child: Busy()),
          )
        : Builder(
            builder: (context) => RoundButton(
              icon: Lucide.plus,
              tooltip: 'Add an action',
              onPressed: () => _add(context),
            ),
          );
    return PageFrame(
      page: AppPage.actions,
      action: add,
      bar: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Semantics(
              header: true,
              child: Text(
                AppPage.actions.title,
                style: context.text.titleMedium,
              ),
            ),
          ),
        ),
        if (_isBusy) const Busy(),
        Builder(
          builder: (context) => Pill(
            icon: Lucide.plus,
            label: 'Add',
            tooltip: 'Add an action',
            isMain: true,
            onPressed: _isBusy ? null : () => _add(context),
          ),
        ),
      ],
      child: PageScroll(
        children: [
          Inset(
            bottom: 6,
            child: TextField(
              controller: _search,
              style: context.text.bodyLarge,
              decoration: const InputDecoration(hintText: 'Search'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (state.run case final run? when run.isRunning) ...[
            const Heading('Running'),
            LineButton(
              leading: run.needsOperator
                  ? Icon(Lucide.circleAlert, color: context.palette.warn)
                  : const Busy(),
              title: run.action.name,
              subtitle: progressOf(run),
              onTap: () => _open(run.action),
            ),
          ],
          if (own.any(fits)) ...[
            const Heading('Yours'),
            for (final action in own)
              if (fits(action)) _line(action),
          ],
          for (final MapEntry(key: id, value: problem)
              in library.broken.entries)
            LineButton(
              icon: Lucide.circleAlert,
              color: context.palette.bad,
              title: id,
              subtitle: problem,
              onTap: () => _edit(id),
            ),
          if (builtIn.any(fits)) ...[
            const Heading('Included'),
            for (final action in builtIn)
              if (fits(action)) _line(action),
          ],
          if (others.isNotEmpty) ...[
            Heading(state.system == 'windows' ? 'For Linux' : 'For Windows'),
            for (final action in others) _line(action),
          ],
          if (own.isEmpty && builtIn.isEmpty && words.isNotEmpty)
            Inset(
              top: 28,
              child: Text(
                'No action contains "$words".',
                textAlign: TextAlign.center,
                style: context.text.bodyMedium!.copyWith(
                  color: context.palette.mute,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Which files of a repository to add.
class _FileChoice extends StatefulWidget {
  const _FileChoice(this.files);

  final List<RemoteFile> files;

  @override
  State<_FileChoice> createState() => _FileChoiceState();
}

class _FileChoiceState extends State<_FileChoice> {
  final _chosen = <RemoteFile>{};
  String _words = '';

  @override
  Widget build(BuildContext context) {
    final files = [
      for (final file in widget.files)
        if (file.path.toLowerCase().contains(_words)) file,
    ];
    final height = MediaQuery.sizeOf(context).height;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Inset(
          bottom: 8,
          child: TextField(
            style: context.text.bodyLarge,
            decoration: const InputDecoration(hintText: 'Search'),
            onChanged: (text) =>
                setState(() => _words = text.trim().toLowerCase()),
          ),
        ),
        SizedBox(
          height: height * 0.45,
          child: ListView.builder(
            itemCount: files.length,
            itemBuilder: (context, index) {
              final file = files[index];
              final parts = file.path.split('/');
              final isOn = _chosen.contains(file);
              return Semantics(
                checked: isOn,
                child: LineButton(
                  leading: TickMark(isOn: isOn),
                  title: parts.last,
                  subtitle: parts.take(parts.length - 1).join(' / '),
                  trailing: null,
                  onTap: () => setState(
                    () => isOn ? _chosen.remove(file) : _chosen.add(file),
                  ),
                ),
              );
            },
          ),
        ),
        Inset(
          top: 14,
          child: FilledButton(
            onPressed: _chosen.isEmpty
                ? null
                : () => Navigator.pop(context, _chosen.toList()),
            child: FitText(
              _chosen.isEmpty ? 'Choose files' : 'Add ${_chosen.length}',
            ),
          ),
        ),
      ],
    );
  }
}
