import 'dart:async';

import 'package:flutter/material.dart';

import '../core/backend.dart';
import '../platform/platform_services.dart';
import 'connection_state.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'remote_path.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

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

  String get sizeText => isDirectory || size == null ? '' : formatSize(size!);
}

/// Files on the PC.
class FilesPage extends StatefulWidget {
  const FilesPage({super.key});

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  /// Bluetooth carries at least about this much per second. Downloads are
  /// often faster.
  static const _bytesPerSecond = 25000;

  /// Ask before transfers that take longer than about a minute.
  static const _largeFile = 1500000;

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

  Backend get _backend => AppScope.read(context).backend;

  Future<void> _open(RemotePath path) async {
    final request = ++_request;
    _path = path;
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

  void _goHome() => _go(RemotePath.home(isWindows: _path.isWindows));

  Future<void> _askPath() async {
    final text = await askText(
      context,
      title: 'Go to a folder',
      note: 'The path on the PC. ~ is the home folder.',
      action: 'Open',
      initial: _path.text,
    );
    if (text == null || !mounted) return;
    _go(RemotePath(text, isWindows: _path.isWindows));
  }

  Future<bool> _isWorthIt(int size) async {
    if (size < _largeFile) return true;
    final minutes = (size / _bytesPerSecond / 60).ceil();
    return confirm(
      context,
      title: 'Copy ${formatSize(size)}?',
      text:
          'Over Bluetooth this takes about $minutes minutes. A USB stick or a '
          'download on the PC is faster.',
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
    final view = _FileView(
      name: entry.name,
      path: path,
      content: _backend.operate('file_read', {
        'path': path,
        'max_bytes': 50000,
      }),
    );
    if (context.isWide) {
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: view,
          ),
        ),
      );
    } else {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => view));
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
      title: 'Delete ${entry.name}?',
      text: entry.isDirectory
          ? 'Deletes the folder $path and everything in it from the PC.'
          : 'Deletes $path from the PC.',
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

  List<MenuEntry> get _places => [
    MenuEntry('Home folder', _goHome, icon: Lucide.house),
    MenuEntry('Go to a folder', _askPath, icon: Lucide.arrowRight),
    MenuEntry('Reload', () => _go(_path), icon: Lucide.refreshCw),
  ];

  List<MenuEntry> _actionsFor(_Entry entry) => [
    if (!entry.isDirectory) ...[
      MenuEntry('View', () => _view(entry), icon: Lucide.fileText),
      MenuEntry('Download', () => _download(entry), icon: Lucide.download),
    ],
    MenuEntry('Rename', () => _rename(entry), icon: Lucide.pencil),
    MenuEntry(
      'Delete',
      () => _delete(entry),
      icon: Lucide.trash2,
      isDestructive: true,
    ),
  ];

  Future<void> _showActions(BuildContext context, _Entry entry) => showMenuOf(
    context,
    title: entry.name,
    subtitle: [
      if (entry.sizeText.isNotEmpty) entry.sizeText,
      if (entry.modified case final modified?) formatDateTime(modified),
    ].join(', '),
    entries: _actionsFor(entry),
  );

  @override
  Widget build(BuildContext context) {
    final agent = AppScope.of(context).agent;
    if (agent == null) return const NoAgent(page: AppPage.files);
    final up = IconButton(
      tooltip: 'Parent folder',
      icon: const Icon(Lucide.arrowUp),
      onPressed: () => _go(_path.parent),
    );
    return PageFrame(
      page: AppPage.files,
      action: Builder(
        builder: (context) => RoundButton(
          icon: Lucide.plus,
          tooltip: 'Add and go to',
          onPressed: () => showMenuOf(
            context,
            title: 'Files',
            entries: [
              MenuEntry('Upload a file here', _upload, icon: Lucide.upload),
              MenuEntry('New folder', _newFolder, icon: Lucide.folderPlus),
              ..._places,
            ],
          ),
        ),
      ),
      bar: [
        up,
        Expanded(
          child: _Crumbs(path: _path, onOpen: _go),
        ),
        Pill(
          icon: Lucide.folderPlus,
          label: 'New folder',
          onPressed: _newFolder,
        ),
        Pill(
          icon: Lucide.upload,
          label: 'Upload',
          isMain: true,
          onPressed: _upload,
        ),
        Builder(
          builder: (context) => IconButton(
            tooltip: 'Go to',
            icon: const Icon(Lucide.ellipsis),
            onPressed: () => showMenuOf(context, entries: _places),
          ),
        ),
      ],
      top: Padding(
        padding: EdgeInsets.only(right: context.gutter - 15),
        child: Row(
          children: [
            Expanded(
              child: _Crumbs(path: _path, onOpen: _go),
            ),
            up,
          ],
        ),
      ),
      child: Builder(
        builder: (context) => AnimatedSwitcher(
          duration: context.motion(Motion.medium),
          switchInCurve: Motion.curve,
          child: KeyedSubtree(
            key: ValueKey((_request, _entries == null && _problem == null)),
            child: _buildList(context),
          ),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    if (_problem case final problem?) {
      return Missing(
        title: 'This folder cannot be shown',
        text: problem,
        actions: [
          OutlinedButton(
            onPressed: () => _go(_path),
            child: const FitText('Try again'),
          ),
        ],
      );
    }
    final entries = _entries;
    if (entries == null) return const Missing(text: 'Loading', isBusy: true);
    if (entries.isEmpty) return const Missing(text: 'This folder is empty.');
    void open(_Entry entry) =>
        entry.isDirectory ? _go(_path.child(entry.name)) : _view(entry);
    if (context.isWide) {
      return ListView.builder(
        physics: onlyWhenLonger,
        padding: context.edges(vertical: 10),
        itemCount: entries.length + 1,
        itemBuilder: (context, index) => index == 0
            ? const _Columns(
                height: 36,
                name: Text('Name'),
                size: Text('Size'),
                changed: Text('Changed'),
              )
            : _WideEntry(
                entry: entries[index - 1],
                onOpen: () => open(entries[index - 1]),
                onAskAction: (context) =>
                    _showActions(context, entries[index - 1]),
              ),
      );
    }
    return ListView.builder(
      physics: onlyWhenLonger,
      padding: context.edges(vertical: 0),
      itemCount: entries.length,
      // With large text, long names take a second line.
      prototypeItem: context.hasLargeText
          ? null
          : _PhoneEntry(
              entry: entries.first,
              onOpen: () {},
              onAskAction: () {},
            ),
      itemBuilder: (context, index) {
        final entry = entries[index];
        return _PhoneEntry(
          entry: entry,
          onOpen: () => open(entry),
          onAskAction: () => _showActions(context, entry),
        );
      },
    );
  }
}

const _fileIcons = [
  (Lucide.fileImage, ['png', 'jpg', 'jpeg', 'gif', 'bmp', 'webp', 'svg']),
  (Lucide.fileArchive, ['zip', '7z', 'rar', 'gz', 'xz', 'tar', 'cab']),
  (Lucide.fileText, ['txt', 'log', 'md', 'pdf', 'doc', 'docx', 'rtf']),
  (Lucide.fileCog, ['exe', 'msi', 'dll', 'sys', 'deb']),
  (Lucide.fileCode, ['json', 'xml', 'ini', 'conf', 'yaml', 'yml', 'reg']),
  (Lucide.fileTerminal, ['ps1', 'bat', 'cmd', 'sh']),
];

IconData _iconFor(_Entry entry) {
  if (entry.isDirectory) return Lucide.folder;
  final extension = entry.name.split('.').last.toLowerCase();
  for (final (icon, extensions) in _fileIcons) {
    if (extensions.contains(extension)) return icon;
  }
  return Lucide.file;
}

class _PhoneEntry extends StatelessWidget {
  const _PhoneEntry({
    required this.entry,
    required this.onOpen,
    required this.onAskAction,
  });

  final _Entry entry;
  final VoidCallback onOpen;
  final VoidCallback onAskAction;

  @override
  Widget build(BuildContext context) => LineButton(
    icon: _iconFor(entry),
    title: entry.name,
    subtitle: [
      if (entry.sizeText.isNotEmpty) entry.sizeText,
      if (entry.modified case final modified?) formatDay(modified),
    ].join(', '),
    end: IconButton(
      tooltip: 'Actions for ${entry.name}',
      icon: Icon(Lucide.ellipsis, size: 18, color: context.palette.faint),
      onPressed: onAskAction,
    ),
    onTap: onOpen,
    onLongPress: onAskAction,
  );
}

/// The columns of the list on computers.
class _Columns extends StatelessWidget {
  const _Columns({
    required this.height,
    this.icon,
    required this.name,
    required this.size,
    required this.changed,
    this.end,
  });

  final double height;
  final Widget? icon;
  final Widget name;
  final Widget size;
  final Widget changed;
  final Widget? end;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: context.gutter),
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: DefaultTextStyle.merge(
        style: context.text.bodySmall,
        child: Row(
          children: [
            SizedBox(
              width: 28,
              child: Align(alignment: Alignment.centerLeft, child: icon),
            ),
            Expanded(child: name),
            const SizedBox(width: 8),
            SizedBox(width: 120, child: size),
            SizedBox(width: 146, child: changed),
            SizedBox(width: 32, child: end),
          ],
        ),
      ),
    ),
  );
}

class _WideEntry extends StatelessWidget {
  const _WideEntry({
    required this.entry,
    required this.onOpen,
    required this.onAskAction,
  });

  final _Entry entry;
  final VoidCallback onOpen;
  final ValueChanged<BuildContext> onAskAction;

  @override
  Widget build(BuildContext context) {
    final numbers = context.text.bodyMedium!.copyWith(
      color: context.palette.mute,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Stack(
      children: [
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onOpen,
            child: _Columns(
              height: context.isPhone ? touchTarget : 42,
              icon: Icon(_iconFor(entry), size: 17),
              name: Text(
                entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.titleSmall,
              ),
              size: Text(entry.sizeText, style: numbers),
              changed: switch (entry.modified) {
                final modified? => Tooltip(
                  message: formatDateTime(modified),
                  child: Text(
                    formatDate(modified),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: numbers,
                  ),
                ),
                null => const SizedBox.shrink(),
              },
              end: Builder(
                builder: (context) => IconButton(
                  tooltip: 'Actions for ${entry.name}',
                  icon: const Icon(Lucide.ellipsis, size: 16),
                  onPressed: () => onAskAction(context),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: context.gutter,
          right: context.gutter,
          bottom: 0,
          child: const Divider(),
        ),
      ],
    );
  }
}

/// The folders on the way to the open one. Each can be opened.
class _Crumbs extends StatelessWidget {
  const _Crumbs({required this.path, required this.onOpen});

  final RemotePath path;
  final ValueChanged<RemotePath> onOpen;

  static String _nameOf(RemotePath path) {
    if (path.text == '~') return 'Home';
    final parts = path.text.split(RegExp(path.isWindows ? r'[/\\]' : '/'))
      ..removeWhere((part) => part.isEmpty);
    return parts.isEmpty ? '/' : parts.last;
  }

  List<RemotePath> _way() {
    final way = [path];
    while (way.first.text != '~') {
      final parent = way.first.parent;
      if (parent.text.length >= way.first.text.length) break;
      way.insert(0, parent);
    }
    return way;
  }

  @override
  Widget build(BuildContext context) {
    final way = _way();
    final palette = context.palette;
    final height = context.isTouch ? touchTarget : 32.0;
    return Align(
      alignment: Alignment.centerLeft,
      heightFactor: 1,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        // The end of a long path matters most.
        reverse: true,
        padding: context.isWide
            ? EdgeInsets.zero
            : EdgeInsets.symmetric(horizontal: context.gutter - 4),
        child: Row(
          children: [
            for (final (index, folder) in way.indexed) ...[
              if (index > 0)
                Icon(
                  Lucide.chevronRight,
                  size: context.isTouch ? 14 : 13,
                  color: palette.mute,
                ),
              Semantics(
                button: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => onOpen(folder),
                    child: Container(
                      constraints: BoxConstraints(
                        minHeight: height,
                        minWidth: context.isTouch ? touchTarget - 12 : 0,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      child: Text(
                        _nameOf(folder),
                        style: index == way.length - 1
                            ? context.text.bodyMedium!.copyWith(
                                fontWeight: const FontWeight(550),
                              )
                            : context.text.bodyMedium!.copyWith(
                                color: palette.mute,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A file of the PC: a page on phones, a window on computers.
class _FileView extends StatelessWidget {
  const _FileView({
    required this.name,
    required this.path,
    required this.content,
  });

  final String name;
  final String path;
  final Future<String> content;

  @override
  Widget build(BuildContext context) => Material(
    color: context.isWide ? context.palette.card : context.palette.page,
    child: SafeArea(
      child: Column(
        children: [
          if (context.isWide)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      path,
                      maxLines: 1,
                      style: context.text.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Lucide.x),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            )
          else ...[
            const SimulatedBar(),
            HeaderRow(
              start: RoundButton(
                icon: Lucide.arrowLeft,
                tooltip: 'Close',
                onPressed: () => Navigator.pop(context),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleMedium,
                  ),
                  const ConnectionLine(isCentered: true),
                ],
              ),
            ),
            const StopPill(),
          ],
          Expanded(
            child: FutureBuilder(
              future: content,
              builder: (context, snapshot) =>
                  snapshot.connectionState == ConnectionState.waiting
                  ? const Missing(text: 'Loading', isBusy: true)
                  : SizedBox(
                      width: double.infinity,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                        child: SelectableText(
                          snapshot.data ?? '${snapshot.error}',
                          style: monospace.copyWith(
                            fontSize: 13,
                            color: context.palette.ink,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    ),
  );
}
