import 'package:flutter/material.dart';

import '../actions/action.dart';
import '../actions/official.dart';
import '../actions/remote.dart';
import '../actions/sources.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

String countOfActions(int count) => count == 1 ? '1 action' : '$count actions';

Future<void> addSource(BuildContext context, RemoteFolder folder) async {
  final source = await AppScope.read(context).actions.addSource(folder);
  if (!context.mounted) return;
  final broken = source.broken.length;
  showMessage(
    context,
    '${countOfActions(source.actions.length)} added from ${source.name}.'
    '${broken == 0
        ? ''
        : broken == 1
        ? ' 1 file cannot be read.'
        : ' $broken files cannot be read.'}',
  );
}

Future<bool> confirmOfficialActions(
  BuildContext context,
  RemoteFolder folder,
) async {
  final count = folder.actions.length;
  return count == 0 ||
      await confirm(
        context,
        title: 'Add the actions of rdbg?',
        text:
            '${countOfActions(count)} from ${folder.url} become a source. '
            'They change only when you check for changes.',
        action: 'Add',
      );
}

class OfficialActions extends StatelessWidget {
  const OfficialActions({super.key, required this.onAdd});

  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final address = Uri.parse(officialActions);
    return LineButton(
      icon: Lucide.packagePlus,
      title: 'Add the actions of rdbg',
      subtitle:
          'From ${address.host}/${address.pathSegments.take(2).join('/')}, '
          'where rdbg is made. Nothing is downloaded before you choose this.',
      wraps: true,
      onTap: onAdd,
    );
  }
}

class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  static const _adding = '';
  String? _busy;

  Future<T?> _work<T>(String name, Future<T> Function() work) async {
    setState(() => _busy = name);
    try {
      return await work();
    } on ActionFormatException catch (problem) {
      if (mounted) showMessage(context, problem.message);
      return null;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _add() async {
    final library = AppScope.read(context).actions;
    final link = await askText(
      context,
      title: 'Add a source',
      note:
          'The address of a repository or a folder on GitHub, GitLab or '
          'Forgejo, or of a web folder with an index.yaml. Its actions are '
          'downloaded now and change only when you check for changes.',
      action: 'Add',
      keyboard: TextInputType.url,
    );
    if (link == null || !mounted) return;
    await _work(_adding, () async {
      final folder = await library.lookAtSource(link);
      if (mounted) await addSource(context, folder);
    });
  }

  Future<void> _addOfficial() async {
    final library = AppScope.read(context).actions;
    final folder = await _work(
      _adding,
      () => library.lookAtSource(officialActions),
    );
    if (folder == null || !mounted) return;
    if (!await confirmOfficialActions(context, folder) || !mounted) return;
    await _work(_adding, () => addSource(context, folder));
  }

  Future<void> _check(ActionSource source) => _work(source.id, () async {
    final library = AppScope.read(context).actions;
    final changes = await library.checkSource(source);
    if (!mounted) return;
    if (changes.isEmpty) {
      return showMessage(context, 'Nothing has changed in ${source.name}.');
    }
    final isWanted = await showSheet<bool>(
      context,
      title: 'Changes in ${source.name}',
      subtitle: 'Nothing is replaced before you agree.',
      builder: (_) => _Changes(changes),
    );
    if (isWanted != true || !mounted) return;
    library.applyChanges(changes);
    showMessage(context, '${source.name} is up to date.');
  });

  Future<void> _remove(ActionSource source) async {
    final isSure = await confirm(
      context,
      title: 'Remove the source?',
      text:
          '"${source.name}" and its ${countOfActions(source.actions.length)} '
          'are removed from this device. Copies that you made stay.',
      action: 'Remove',
      isDestructive: true,
    );
    if (!isSure || !mounted) return;
    AppScope.read(context).actions.removeSource(source);
  }

  @override
  Widget build(BuildContext context) {
    final library = AppScope.of(context).actions;
    final sources = library.sources;
    final official = library.hasOfficialActions
        ? null
        : OfficialActions(onAdd: _busy == null ? _addOfficial : null);
    final isAdding = _busy == _adding;
    return PageFrame(
      page: AppPage.sources,
      action: isAdding
          ? const SizedBox.square(
              dimension: touchTarget,
              child: Center(child: Busy()),
            )
          : RoundButton(
              icon: Lucide.plus,
              tooltip: 'Add a source',
              onPressed: _busy == null ? _add : null,
            ),
      bar: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Lucide.arrowLeft),
          onPressed: () => context.pages.jump(AppPage.actions),
        ),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(AppPage.sources.title, style: context.text.titleMedium),
          ),
        ),
        if (isAdding) const Busy(),
        Pill(
          icon: Lucide.plus,
          label: 'Add',
          tooltip: 'Add a source',
          isMain: true,
          onPressed: _busy == null ? _add : null,
        ),
      ],
      child: sources.isEmpty
          ? Missing(
              title: 'No sources yet',
              text:
                  'A source is a repository or a web folder with actions, for '
                  'example one that your team shares. Its actions appear in '
                  'the list, and they change only when you check for changes.',
              actions: [?official],
            )
          : PageScroll(
              children: [
                for (final (index, source) in sources.indexed)
                  _Source(
                    source: source,
                    isFirst: index == 0,
                    isChecking: _busy == source.id,
                    onCheck: _busy == null ? () => _check(source) : null,
                    onRemove: _busy == null ? () => _remove(source) : null,
                  ),
                if (official != null) ...[const SizedBox(height: 36), official],
              ],
            ),
    );
  }
}

class _Source extends StatelessWidget {
  const _Source({
    required this.source,
    required this.isFirst,
    required this.isChecking,
    required this.onCheck,
    required this.onRemove,
  });

  final ActionSource source;
  final bool isFirst;
  final bool isChecking;
  final VoidCallback? onCheck;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Inset(
        top: isFirst ? 0 : 36,
        bottom: 6,
        child: Semantics(
          header: true,
          child: Text(source.name, style: context.text.titleLarge),
        ),
      ),
      if (source.url.isNotEmpty) Fact('Address', source.url),
      Fact('Actions', '${source.actions.length}'),
      if (source.fetched case final fetched?)
        Fact('Fetched', formatDateTime(fetched.toLocal())),
      if (source.broken.isNotEmpty) ...[
        const Heading('Cannot be read', top: 18),
        for (final MapEntry(key: path, value: problem) in source.broken.entries)
          LineButton(
            icon: Lucide.circleAlert,
            color: context.palette.bad,
            title: path,
            subtitle: problem,
            trailing: null,
            wraps: true,
          ),
      ],
      Inset(
        top: 16,
        child: Row(
          spacing: 10,
          children: [
            if (source.url.isNotEmpty)
              Expanded(
                child: OutlinedButton(
                  onPressed: onCheck,
                  child: FitText(isChecking ? 'Checking' : 'Check for changes'),
                ),
              ),
            Expanded(
              child: OutlinedButton(
                onPressed: onRemove,
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.palette.bad,
                ),
                child: const FitText('Remove'),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _Changes extends StatelessWidget {
  const _Changes(this.changes);

  final SourceChanges changes;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.5,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (title, icon, actions) in [
                ('New', Lucide.plus, changes.added),
                ('Changed', Lucide.pencil, changes.changed),
                ('Removed', Lucide.trash2, changes.removed),
              ])
                if (actions.isNotEmpty) ...[
                  Heading(title, top: 12),
                  for (final action in actions)
                    LineButton(
                      icon: action.risks.isEmpty ? icon : Lucide.circleAlert,
                      color: action.risks.isEmpty ? null : context.palette.warn,
                      title: action.name,
                      subtitle: [action.path, ...action.risks].join('\n'),
                      trailing: null,
                      wraps: true,
                    ),
                ],
            ],
          ),
        ),
      ),
      Inset(
        top: 14,
        child: Row(
          spacing: 10,
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context, false),
                child: const FitText('Leave as it is'),
              ),
            ),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const FitText('Replace'),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
