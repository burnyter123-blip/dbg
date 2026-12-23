import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/backend.dart';
import '../platform/platform_services.dart';
import 'common.dart';
import 'edges.dart';
import 'remote_path.dart';
import 'theme.dart';

class _Entry {
  _Entry(Map<String, Object?> json)
    : name = json['name'] as String,
      isDirectory = json['directory'] as bool,
      size = json['size'] as int?,
      modified = switch (json['modified']) {
        final int seconds => DateTime.fromMillisecondsSinceEpoch(
          seconds * 1000,
        ),
        _ => null,
      };

  final String name;
  final bool isDirectory;
  final int? size;
  final DateTime? modified;
}

enum _FileAction { view, download, rename, delete }

/// Files on the client.
class FilesPage extends StatefulWidget {
  const FilesPage({super.key, required this.openDevicePage});

  final VoidCallback openDevicePage;

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  /// Bluetooth carries about this much per second.
  static const _bytesPerSecond = 12500;

  /// Ask before transfers that take longer than about a minute.
  static const _largeFile = 750000;

  final _pathField = TextEditingController();
  String? _session;
  RemotePath _path = RemotePath.home(isWindows: false);
  List<_Entry>? _entries;
  String? _problem;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final agent = AppScope.of(context).agent;
    if (agent?.sessionCode == _session) return;
    _session = agent?.sessionCode;
    if (agent != null) _open(RemotePath.home(isWindows: agent.isWindows));
  }

  @override
  void dispose() {
    _pathField.dispose();
    super.dispose();
  }

  Backend get _backend => AppScope.read(context).backend;

  Future<void> _open(RemotePath path) async {
    final request = ++_request;
    _path = path;
    _pathField.text = path.text;
    _entries = null;
    _problem = null;
    try {
      final list =
          await _backend.call('list_directory', {'path': path.text}) as List;
      if (!mounted || request != _request) return;
      final entries = [
        for (final entry in list.cast<Map<String, Object?>>()) _Entry(entry),
      ];
      setState(
        () => _entries = [
          ...entries.where((entry) => entry.isDirectory),
          ...entries.where((entry) => !entry.isDirectory),
        ],
      );
    } on BackendException catch (problem) {
      if (!mounted || request != _request) return;
      setState(() => _problem = problem.message);
    }
  }

  void _go(RemotePath path) => setState(() {
    unawaited(_open(path));
  });

  Future<bool> _isWorthIt(int size) async {
    if (size < _largeFile) return true;
    final minutes = (size / _bytesPerSecond / 60).ceil();
    return confirm(
      context,
      text:
          'This file has ${formatSize(size)}. Over Bluetooth it takes about '
          '$minutes minutes. A USB stick or a download on the client is '
          'faster.',
      action: 'Copy anyway',
    );
  }

  Future<void> _run(String tool, Map<String, Object?> arguments) async {
    final result = await guarded(context, _backend.operate(tool, arguments));
    if (!mounted || result == null) return;
    showMessage(context, result);
    _go(_path);
  }

  Future<void> _upload() async {
    final platform = AppScope.read(context).platform;
    final file = await guarded(context, platform.pickFile());
    if (file == null || !mounted) return;
    if (!await _isWorthIt(file.size ?? 0) || !mounted) return;
    final folder = _path;
    final result = await guarded(context, _copyIn(file, folder));
    if (!mounted || result == null) return;
    showMessage(
      context,
      context.isPhone ? 'Uploaded ${file.name}, checksum verified.' : result,
    );
    if (_path.text == folder.text) _go(_path);
  }

  Future<String> _copyIn(PickedFile file, RemotePath folder) async {
    try {
      return await _backend.operate('upload', {
        'local_path': await file.open(),
        'remote_path': folder.child(file.name).text,
      });
    } finally {
      await file.close();
    }
  }

  Future<void> _download(_Entry entry) async {
    final path = _path.child(entry.name).text;
    if (!await _isWorthIt(entry.size ?? 0) || !mounted) return;
    final platform = AppScope.read(context).platform;
    final destination = await guarded(
      context,
      platform.pickDestination(entry.name),
    );
    if (destination == null || !mounted) return;
    final result = await guarded(context, _copyOut(path, destination));
    if (!mounted || result == null) return;
    showMessage(
      context,
      context.isPhone ? 'Downloaded ${entry.name}, checksum verified.' : result,
    );
  }

  Future<String> _copyOut(String path, Destination destination) async {
    var success = false;
    try {
      final result = await _backend.operate('download', {
        'remote_path': path,
        'local_path': destination.path,
      });
      success = true;
      return result;
    } finally {
      await destination.finish(success: success);
    }
  }

  Future<void> _view(_Entry entry) async {
    final path = _path.child(entry.name).text;
    final content = _backend.operate('file_read', {
      'path': path,
      'max_bytes': 50000,
    });
    if (context.isWide) {
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: _TextView(path: path, content: content),
          ),
        ),
      );
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _TextView(path: path, content: content),
        ),
      );
    }
  }

  Future<void> _rename(_Entry entry) async {
    final name = await askText(
      context,
      title: 'Rename ${entry.name}',
      action: 'Rename',
      initial: entry.name,
    );
    if (name == null || name == entry.name || !mounted) return;
    await _run('file_move', {
      'from': _path.child(entry.name).text,
      'to': _path.child(name).text,
    });
  }

  Future<void> _delete(_Entry entry) async {
    final path = _path.child(entry.name).text;
    final sure = await confirm(
      context,
      text: entry.isDirectory
          ? 'Delete the folder $path and everything in it from the client?'
          : 'Delete $path from the client?',
      action: 'Delete',
      isDestructive: true,
    );
    if (!sure || !mounted) return;
    await _run('file_delete', {'path': path, 'recursive': entry.isDirectory});
  }

  Future<void> _newFolder() async {
    final name = await askText(context, title: 'New folder', action: 'Create');
    if (name == null || !mounted) return;
    await _run('file_mkdir', {'path': _path.child(name).text});
  }

  Future<void> _askAction(_Entry entry) async {
    final action = await showModalBottomSheet<_FileAction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _ActionSheet(entry: entry),
    );
    if (action != null && mounted) _act(entry, action);
  }

  void _act(_Entry entry, _FileAction action) {
    switch (action) {
      case _FileAction.view:
        _view(entry);
      case _FileAction.download:
        _download(entry);
      case _FileAction.rename:
        _rename(entry);
      case _FileAction.delete:
        _delete(entry);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final agent = state.agent;
    if (agent == null) return NoAgent(openDevicePage: widget.openDevicePage);
    final transfers = [
      for (final entry in state.running)
        if (entry.tool == 'upload' || entry.tool == 'download') entry,
    ];
    return PageFrame(
      top: _places(context, agent),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final transfer in transfers) _Transfer(entry: transfer),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.m,
              Space.s,
              Space.m,
              Space.s,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: Space.s,
              children: [
                Flexible(
                  child: OutlinedButton.icon(
                    onPressed: _newFolder,
                    icon: const Icon(
                      Icons.create_new_folder_outlined,
                      size: 20,
                    ),
                    label: const FitText('New folder'),
                  ),
                ),
                Flexible(
                  child: Tooltip(
                    message: 'Upload a file here',
                    child: FilledButton.icon(
                      onPressed: _upload,
                      icon: const Icon(Icons.upload, size: 20),
                      label: const FitText('Upload'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      child: Builder(
        builder: (context) => AnimatedSwitcher(
          duration: context.motion(Motion.medium),
          switchInCurve: Motion.curve,
          child: KeyedSubtree(
            key: ValueKey((_request, _entries == null && _problem == null)),
            child: _list(context),
          ),
        ),
      ),
    );
  }

  Widget _places(BuildContext context, AgentInfo agent) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, Space.m, Space.xs),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Parent folder',
          icon: const Icon(Icons.arrow_upward),
          onPressed: () => _go(_path.parent),
        ),
        IconButton(
          tooltip: 'Home folder',
          icon: const Icon(Icons.home_outlined),
          onPressed: () => _go(RemotePath.home(isWindows: agent.isWindows)),
        ),
        const SizedBox(width: Space.xs),
        Expanded(
          child: TextField(
            controller: _pathField,
            style: monospace.copyWith(
              fontSize: 14,
              color: context.colors.onSurface,
            ),
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: 'Path',
              suffixIcon: IconButton(
                tooltip: 'Reload',
                icon: const Icon(Icons.refresh),
                onPressed: () => _go(_path),
              ),
            ),
            onSubmitted: (text) =>
                _go(RemotePath(text, isWindows: agent.isWindows)),
          ),
        ),
      ],
    ),
  );

  Widget _list(BuildContext context) {
    if (_problem case final problem?) {
      return Missing(problem, icon: Icons.folder_off_outlined);
    }
    final entries = _entries;
    if (entries == null) return const Missing('Loading', isBusy: true);
    if (entries.isEmpty) {
      return const Missing(
        'This folder is empty.',
        icon: Icons.folder_open_outlined,
      );
    }
    // Android enlarges small text more than a height of this size.
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return ListView.builder(
      physics: onlyWhenLonger,
      padding: context.edges(horizontal: 0, vertical: Space.xs),
      itemCount: entries.length,
      itemExtent: textScale * (context.isWide && !context.isPhone ? 36 : 60),
      itemBuilder: (context, index) {
        final entry = entries[index];
        return _EntryRow(
          entry: entry,
          onOpen: () =>
              entry.isDirectory ? _go(_path.child(entry.name)) : _view(entry),
          onAction: (action) => _act(entry, action),
          onAskAction: () => _askAction(entry),
        );
      },
    );
  }
}

const _fileIcons = [
  (Icons.image_outlined, ['png', 'jpg', 'jpeg', 'gif', 'bmp', 'webp', 'svg']),
  (Icons.folder_zip_outlined, ['zip', '7z', 'rar', 'gz', 'xz', 'tar', 'cab']),
  (Icons.article_outlined, ['txt', 'log', 'md', 'pdf', 'doc', 'docx', 'rtf']),
  (Icons.settings_applications_outlined, ['exe', 'msi', 'dll', 'sys', 'deb']),
  (Icons.data_object, ['json', 'xml', 'ini', 'conf', 'yaml', 'yml', 'reg']),
  (Icons.terminal, ['ps1', 'bat', 'cmd', 'sh']),
];

IconData _iconFor(_Entry entry) {
  if (entry.isDirectory) return Icons.folder;
  final extension = entry.name.split('.').last.toLowerCase();
  for (final (icon, extensions) in _fileIcons) {
    if (extensions.contains(extension)) return icon;
  }
  return Icons.insert_drive_file_outlined;
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.onOpen,
    required this.onAction,
    required this.onAskAction,
  });

  final _Entry entry;
  final VoidCallback onOpen;
  final ValueChanged<_FileAction> onAction;
  final VoidCallback onAskAction;

  @override
  Widget build(BuildContext context) {
    final small = context.text.bodySmall!.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final size = entry.isDirectory || entry.size == null
        ? ''
        : formatSize(entry.size!);
    final modified = switch (entry.modified) {
      final modified? => formatDate(modified),
      null => '',
    };
    final name = Text(
      entry.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.text.titleSmall!.copyWith(
        fontWeight: entry.isDirectory ? FontWeight.w500 : FontWeight.w400,
      ),
    );
    final icon = Icon(
      _iconFor(entry),
      size: 24,
      color: entry.isDirectory
          ? context.colors.primary
          : context.colors.onSurfaceVariant,
    );
    final tooltip = 'Actions for ${entry.name}';
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onOpen,
        onLongPress: context.isWide ? null : onAskAction,
        child: Padding(
          padding: const EdgeInsets.only(left: Space.l, right: Space.xs),
          child: Row(
            children: [
              icon,
              const SizedBox(width: Space.l),
              if (context.isWide) ...[
                Expanded(child: name),
                SizedBox(
                  width: 90,
                  child: Text(size, style: small, textAlign: TextAlign.right),
                ),
                const SizedBox(width: Space.xl),
                SizedBox(width: 140, child: Text(modified, style: small)),
                PopupMenuButton<_FileAction>(
                  tooltip: tooltip,
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.more_vert, size: 20),
                  onSelected: onAction,
                  itemBuilder: (_) => [
                    for (final (action, label, _) in _actionsFor(entry))
                      PopupMenuItem(value: action, child: Text(label)),
                  ],
                ),
              ] else ...[
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      name,
                      Text(
                        [
                          if (size.isNotEmpty) size,
                          if (modified.isNotEmpty) modified,
                        ].join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: tooltip,
                  icon: const Icon(Icons.more_vert),
                  onPressed: onAskAction,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

List<(_FileAction, String, IconData)> _actionsFor(_Entry entry) => [
  if (!entry.isDirectory) ...const [
    (_FileAction.view, 'View', Icons.visibility_outlined),
    (_FileAction.download, 'Download', Icons.download),
  ],
  const (_FileAction.rename, 'Rename', Icons.edit_outlined),
  const (_FileAction.delete, 'Delete', Icons.delete_outline),
];

/// What can be done with a file or folder, close to the thumb.
class _ActionSheet extends StatelessWidget {
  const _ActionSheet({required this.entry});

  final _Entry entry;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.s),
            child: Text(
              entry.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleMedium,
            ),
          ),
          for (final (action, label, icon) in _actionsFor(entry))
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: Space.xl),
              minTileHeight: 56,
              leading: Icon(icon),
              title: Text(label, style: context.text.bodyLarge),
              iconColor: action == _FileAction.delete
                  ? context.states.bad
                  : null,
              onTap: () => Navigator.pop(context, action),
            ),
        ],
      ),
    ),
  );
}

class _Transfer extends StatelessWidget {
  const _Transfer({required this.entry});

  final ActivityEntry entry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
    child: Panel(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.l,
        vertical: Space.m,
      ),
      child: Row(
        children: [
          const Busy(),
          const SizedBox(width: Space.m),
          Expanded(
            child: Text(
              '${entry.tool == 'upload' ? 'Uploading' : 'Downloading'} '
              '${entry.arguments['remote_path']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
  );
}

/// A file of the client: a page on phones, a window on computers.
class _TextView extends StatelessWidget {
  const _TextView({required this.path, required this.content});

  final String path;
  final Future<String> content;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.surface,
    child: PageFrame(
      top: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.s,
          Space.xs,
          Space.l,
          Space.xs,
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Close',
              icon: Icon(context.isWide ? Icons.close : Icons.arrow_back),
              onPressed: () => Navigator.pop(context),
            ),
            const SizedBox(width: Space.s),
            Expanded(
              child: SelectableText(
                path,
                minLines: 1,
                maxLines: 2,
                style: monospace.copyWith(
                  fontWeight: FontWeight.w600,
                  color: context.colors.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
      child: Builder(
        builder: (context) => FutureBuilder(
          future: content,
          builder: (context, snapshot) =>
              snapshot.connectionState == ConnectionState.waiting
              ? const Missing('Loading', isBusy: true)
              : SingleChildScrollView(
                  padding: context.edges(),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SelectableText(
                      snapshot.data ?? '${snapshot.error}',
                      style: monospace.copyWith(
                        color: context.colors.onSurface,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    ),
  );
}
