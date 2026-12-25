import 'package:flutter/material.dart';

import '../actions/action.dart';
import '../actions/official.dart';
import '../actions/remote.dart';
import '../actions/runner.dart';
import '../app_state.dart';
import '../core/backend.dart';
import 'action_icons.dart';
import 'action_inputs.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'sources_page.dart';
import 'theme.dart';
import 'widgets.dart';

String? runningAction(AppState state) => switch (state.run) {
  final run? when run.isRunning => '${run.action.name}: ${progressOf(run)}',
  _ => null,
};

String progressOf(ActionRun run) => run.current?.phase == StepPhase.failed
    ? 'a step has failed'
    : run.needsOperator
    ? 'waits for you'
    : 'step ${run.finished + 1} of ${run.steps.length}';

class ActionsPage extends StatefulWidget {
  const ActionsPage({super.key});

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage> {
  final _search = TextEditingController();
  bool _isBusy = false;
  bool _showsAllSystems = false;
  String? _category;

  static const _uncategorised = '';

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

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

  void _openSources() => context.pages.open(AppPage.sources);

  void _add(BuildContext button) => showMenuOf(
    button,
    title: 'Add an action',
    entries: [
      MenuEntry('From a link', _addLink, icon: Lucide.link),
      MenuEntry('From a file', _addFile, icon: Lucide.file),
      MenuEntry('From a source', _openSources, icon: AppPage.sources.icon),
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
          'A file, or a repository or folder on GitHub, GitLab or Forgejo. '
          'Actions and DuckyScript for Flipper Zero or Rubber Ducky work.',
      action: 'Look',
      keyboard: TextInputType.url,
    );
    if (link == null || !mounted) return;
    switch (await _busily(() => library.look(link))) {
      case final RemoteFile file:
        await _busily(() => _copy([file]));
      case final RemoteFolder folder:
        await _addFolder(folder);
      case null:
    }
  }

  Future<void> _addOfficial() async {
    final library = AppScope.read(context).actions;
    final folder = await _busily(() => library.lookAtSource(officialActions));
    if (folder == null || !mounted) return;
    if (!await confirmOfficialActions(context, folder) || !mounted) return;
    await _busily(() => addSource(context, folder));
  }

  Future<T?> _busily<T>(Future<T> Function() work) async {
    setState(() => _isBusy = true);
    try {
      return await work();
    } on ActionFormatException catch (problem) {
      if (mounted) showMessage(context, problem.message);
      return null;
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _addFolder(RemoteFolder folder) async {
    final actions = folder.actions.length;
    final files = folder.importable;
    if (!mounted) return;
    if (actions == 0 && files.isEmpty) {
      return showMessage(context, 'There are no actions in this place.');
    }
    final asSource = await showSheet<bool>(
      context,
      title: folder.name,
      subtitle: 'This link leads to a folder.',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (actions > 0)
            LineButton(
              icon: AppPage.sources.icon,
              title: 'Add as a source',
              subtitle:
                  '${countOfActions(actions)}. They stay as they are there, '
                  'and you can check for changes later.',
              wraps: true,
              onTap: () => Navigator.pop(context, true),
            ),
          if (files.isNotEmpty)
            LineButton(
              icon: Lucide.copy,
              title: 'Copy single files',
              subtitle:
                  'Actions and DuckyScript that you choose become your own.',
              wraps: true,
              onTap: () => Navigator.pop(context, false),
            ),
        ],
      ),
    );
    if (asSource == null || !mounted) return;
    if (asSource) {
      await _busily(() => addSource(context, folder));
      return;
    }
    final chosen = files.length == 1
        ? files
        : await showSheet<List<RemoteFile>>(
            context,
            title: 'Choose actions',
            subtitle: '${files.length} files found',
            builder: (_) => _FileChoice(files),
          );
    if (chosen != null && mounted) await _busily(() => _copy(chosen));
  }

  Future<void> _copy(List<RemoteFile> files) async {
    final library = AppScope.read(context).actions;
    final added = <PcAction>[];
    final problems = <String, String>{};
    for (final file in files) {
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
  }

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

  static String _keyOf(PcAction action) =>
      action.category?.trim().toLowerCase() ?? _uncategorised;

  static int _byName(PcAction left, PcAction right) =>
      left.name.toLowerCase().compareTo(right.name.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final library = state.actions;
    final system = state.system;
    final words = _search.text.trim().toLowerCase();
    final origins = {
      for (final source in library.sources)
        for (final action in source.actions) action: source.name,
    };
    final all = library.all.toList();
    final others = all.where((action) => !action.fits(system)).length;
    final offered = [
      for (final action in all)
        if (_showsAllSystems || action.fits(system)) action,
    ];
    final names = <String, String>{
      for (final action in offered)
        if (action.category case final category?)
          _keyOf(action): category.trim(),
    };
    final categories = names.keys.toList()
      ..sort()
      ..addAll([
        if (names.isNotEmpty &&
            offered.any((action) => _keyOf(action) == _uncategorised))
          _uncategorised,
      ]);
    final chosen = categories.contains(_category) ? _category : null;
    final found = [
      for (final action in offered)
        if ((chosen == null || _keyOf(action) == chosen) &&
            [
              action.name,
              action.description,
              action.category,
              action.author,
              origins[action],
            ].nonNulls.join('\n').toLowerCase().contains(words))
          action,
    ]..sort(_byName);
    String titleOf(String key) => key == _uncategorised ? 'Other' : names[key]!;
    final chips = [
      Pill(
        label: 'All',
        isHeld: chosen == null,
        onPressed: () => setState(() => _category = null),
      ),
      for (final key in categories)
        Pill(
          label: titleOf(key),
          isHeld: chosen == key,
          onPressed: () =>
              setState(() => _category = chosen == key ? null : key),
        ),
    ];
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
        Pill(
          icon: AppPage.sources.icon,
          label: 'Sources',
          tooltip: AppPage.sources.title,
          onPressed: _openSources,
        ),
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
            child: SearchField(controller: _search, hint: 'Search actions'),
          ),
          if (categories.length > 1)
            if (context.isTouch)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: context.gutter),
                child: Row(spacing: 8, children: chips),
              )
            else
              Inset(
                top: 6,
                child: Wrap(spacing: 8, runSpacing: 8, children: chips),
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
          for (final key in categories)
            if (found.any((action) => _keyOf(action) == key)) ...[
              Heading(titleOf(key)),
              for (final action in found)
                if (_keyOf(action) == key)
                  _line(action, origins[action], system),
            ],
          if (categories.isEmpty)
            for (final action in found) _line(action, origins[action], system),
          if (all.isEmpty && library.broken.isEmpty) ...[
            Inset(
              top: 28,
              bottom: 18,
              child: Text(
                'No actions yet. Add one, or begin with the ones of rdbg.',
                textAlign: TextAlign.center,
                style: context.text.bodyMedium!.copyWith(
                  color: context.palette.mute,
                ),
              ),
            ),
            if (!library.hasOfficialActions)
              OfficialActions(onAdd: _isBusy ? null : _addOfficial),
          ] else if (found.isEmpty && (words.isNotEmpty || chosen != null))
            Inset(
              top: 28,
              child: Text(
                words.isEmpty
                    ? 'There is no such action.'
                    : 'No action contains "$words".',
                textAlign: TextAlign.center,
                style: context.text.bodyMedium!.copyWith(
                  color: context.palette.mute,
                ),
              ),
            ),
          if (library.broken.isNotEmpty ||
              library.sources.any((source) => source.broken.isNotEmpty)) ...[
            const Heading('Cannot be read'),
            for (final MapEntry(key: id, value: problem)
                in library.broken.entries)
              LineButton(
                icon: Lucide.circleAlert,
                color: context.palette.bad,
                title: id,
                subtitle: problem,
                onTap: () => _edit(id),
              ),
            for (final source in library.sources)
              if (source.broken.isNotEmpty)
                LineButton(
                  icon: Lucide.circleAlert,
                  color: context.palette.bad,
                  title: source.name,
                  subtitle: source.broken.length == 1
                      ? '1 file of this source cannot be read'
                      : '${source.broken.length} files of this source cannot '
                            'be read',
                  onTap: _openSources,
                ),
          ],
          if (system != null && others > 0) ...[
            const SizedBox(height: 18),
            Semantics(
              checked: _showsAllSystems,
              child: LineButton(
                leading: TickMark(isOn: _showsAllSystems),
                title: 'Show all systems',
                subtitle:
                    '${countOfActions(others)} for another system than '
                    '${systemNames([system])}',
                trailing: null,
                onTap: () =>
                    setState(() => _showsAllSystems = !_showsAllSystems),
              ),
            ),
          ],
          if (!context.isWide)
            LineButton(
              icon: AppPage.sources.icon,
              title: 'Sources',
              subtitle: switch (library.sources.length) {
                0 => 'Add actions from a repository',
                1 => library.sources.single.name,
                final count => '$count sources',
              },
              onTap: _openSources,
            ),
        ],
      ),
    );
  }

  Widget _line(PcAction action, String? origin, String? system) {
    final fits = action.fits(system);
    return LineButton(
      icon: iconOfAction(action),
      title: action.name,
      subtitle: fits
          ? action.description
          : 'For ${systemNames(action.systems)}. ${action.description}',
      note: origin,
      isMuted: !fits,
      onTap: () => _open(action),
    );
  }
}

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
