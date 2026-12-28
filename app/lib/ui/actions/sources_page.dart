import 'package:flutter/material.dart';

import '../../actions/action.dart';
import '../../actions/official.dart';
import '../../actions/remote.dart';
import '../../actions/sources.dart';
import '../format.dart';
import '../frame.dart';
import '../icons.dart';
import '../navigation.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';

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

class UnreadableLine extends StatelessWidget {
  const UnreadableLine(this.name, this.problem, {super.key, this.onTap});

  final String name;
  final String problem;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => LineButton(
    icon: Lucide.circleAlert,
    color: context.palette.bad,
    title: name,
    subtitle: problem,
    trailing: onTap == null ? null : Lucide.chevronRight,
    wraps: onTap == null,
    onTap: onTap,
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
          'From ${address.host}/${address.pathSegments.take(2).join('/')}',
      wraps: true,
      onTap: onAdd,
    );
  }
}

const addingMark = SizedBox.square(
  dimension: touchTarget,
  child: Center(child: Busy()),
);

mixin AddsActions<T extends StatefulWidget> on State<T> {
  static const adding = '';
  String? busyWith;

  bool get isBusy => busyWith != null;

  Future<R?> busily<R>(
    Future<R> Function() work, {
    String name = adding,
  }) async {
    setState(() => busyWith = name);
    try {
      return await work();
    } on ActionFormatException catch (problem) {
      if (mounted) showMessage(context, problem.message);
      return null;
    } finally {
      if (mounted) setState(() => busyWith = null);
    }
  }

  Future<void> addOfficial() async {
    final library = AppScope.read(context).actions;
    final folder = await busily(() => library.lookAtSource(officialActions));
    if (folder == null || !mounted) return;
    final count = folder.actions.length;
    if (count > 0) {
      final isSure = await confirm(
        context,
        title: 'Add the actions of rdbg?',
        text: '${countOfActions(count)} from ${folder.url}',
        action: 'Add',
      );
      if (!isSure || !mounted) return;
    }
    await busily(() => addSource(context, folder));
  }
}

class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> with AddsActions {
  Future<void> _add() async {
    final library = AppScope.read(context).actions;
    final link = await askText(
      context,
      title: 'Add a source',
      note:
          'A repository or folder on GitHub, GitLab or Forgejo, or a '
          'web folder with an index.yaml.',
      action: 'Add',
      keyboard: TextInputType.url,
    );
    if (link == null || !mounted) return;
    await busily(() async {
      final folder = await library.lookAtSource(link);
      if (mounted) await addSource(context, folder);
    });
  }

  Future<void> _check(ActionSource source) => busily(name: source.id, () async {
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
      builder: (_) => [_Changes(changes)],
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
          '"${source.name}" and its '
          '${countOfActions(source.actions.length)} are removed. Your '
          'own copies stay.',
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
        : OfficialActions(onAdd: isBusy ? null : addOfficial);
    final isAdding = busyWith == AddsActions.adding;
    return PageFrame(
      page: AppPage.sources,
      action: isAdding
          ? addingMark
          : RoundButton(
              icon: Lucide.plus,
              tooltip: 'Add a source',
              onPressed: isBusy ? null : _add,
            ),
      bar: barWithBack(
        AppPage.sources.title,
        onBack: () => context.pages.jump(AppPage.actions),
        end: [
          if (isAdding) const Busy(),
          Pill(
            icon: Lucide.plus,
            label: 'Add',
            tooltip: 'Add a source',
            isMain: true,
            onPressed: isBusy ? null : _add,
          ),
        ],
      ),
      child: sources.isEmpty
          ? Missing(
              title: 'No sources yet',
              text:
                  'Add a repository or web folder with actions, such as one '
                  'that your team shares.',
              actions: [?official],
            )
          : PageScroll(
              children: [
                for (final (index, source) in sources.indexed)
                  _Source(
                    source: source,
                    isFirst: index == 0,
                    isChecking: busyWith == source.id,
                    onCheck: isBusy ? null : () => _check(source),
                    onRemove: isBusy ? null : () => _remove(source),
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
        child: HeaderText(source.name, style: context.text.titleLarge),
      ),
      if (source.url.isNotEmpty) Fact('Address', source.url),
      Fact('Actions', '${source.actions.length}'),
      if (source.fetched case final fetched?)
        Fact('Fetched', formatDateTime(fetched.toLocal())),
      if (source.broken.isNotEmpty) ...[
        const Heading('Cannot be read', top: 18),
        for (final MapEntry(key: path, value: problem) in source.broken.entries)
          UnreadableLine(path, problem),
      ],
      Inset(
        top: 16,
        child: ButtonRow([
          if (source.url.isNotEmpty)
            SideButton(isChecking ? 'Checking' : 'Check for changes', onCheck),
          SideButton('Remove', onRemove, isDestructive: true),
        ]),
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
        child: ButtonRow([
          SideButton('Leave as it is', () => Navigator.pop(context, false)),
          MainButton('Replace', () => Navigator.pop(context, true)),
        ]),
      ),
    ],
  );
}
