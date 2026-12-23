import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/backend.dart';
import '../platform/platform_services.dart';
import 'common.dart';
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
    await showDialog<void>(
      context: context,
      builder: (context) => _TextView(
        path: path,
        content: _backend.operate('file_read', {
          'path': path,
          'max_bytes': 50000,
        }),
      ),
    );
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
    );
    if (!sure || !mounted) return;
    await _run('file_delete', {'path': path, 'recursive': entry.isDirectory});
  }

  Future<void> _newFolder() async {
    final name = await askText(context, title: 'New folder', action: 'Create');
    if (name == null || !mounted) return;
    await _run('file_mkdir', {'path': _path.child(name).text});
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
    final isNarrow = MediaQuery.sizeOf(context).width < 600;
    final field = TextField(
      controller: _pathField,
      style: monospace,
      autocorrect: false,
      enableSuggestions: false,
      decoration: const InputDecoration(hintText: 'Path'),
      onSubmitted: (text) => _go(RemotePath(text, isWindows: agent.isWindows)),
    );
    return Column(
      children: [
        if (isNarrow)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: field,
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            6,
            isNarrow ? 2 : 8,
            6,
            isNarrow ? 2 : 8,
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Parent folder',
                icon: const Icon(Icons.arrow_upward, size: 20),
                onPressed: () => _go(_path.parent),
              ),
              IconButton(
                tooltip: 'Home folder',
                icon: const Icon(Icons.home_outlined, size: 20),
                onPressed: () =>
                    _go(RemotePath.home(isWindows: agent.isWindows)),
              ),
              if (isNarrow) const Spacer() else Expanded(child: field),
              IconButton(
                tooltip: 'Reload',
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: () => _go(_path),
              ),
              IconButton(
                tooltip: 'New folder',
                icon: const Icon(Icons.create_new_folder_outlined, size: 20),
                onPressed: _newFolder,
              ),
              IconButton(
                tooltip: 'Upload a file here',
                icon: const Icon(Icons.upload_file_outlined, size: 20),
                onPressed: _upload,
              ),
            ],
          ),
        ),
        const Divider(),
        for (final transfer in transfers) _Transfer(entry: transfer),
        Expanded(child: _list(context)),
      ],
    );
  }

  Widget _list(BuildContext context) {
    if (_problem case final problem?) return Missing(problem);
    final entries = _entries;
    if (entries == null) return const Missing('Loading');
    if (entries.isEmpty) return const Missing('This folder is empty.');
    // Android enlarges small text more than a height of this size.
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return ListView.builder(
      itemCount: entries.length,
      itemExtent: textScale * (context.isWide && !context.isPhone ? 30 : 56),
      itemBuilder: (context, index) {
        final entry = entries[index];
        return _EntryRow(
          entry: entry,
          onOpen: () =>
              entry.isDirectory ? _go(_path.child(entry.name)) : _view(entry),
          onAction: (action) => _act(entry, action),
        );
      },
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.onOpen,
    required this.onAction,
  });

  final _Entry entry;
  final VoidCallback onOpen;
  final ValueChanged<_FileAction> onAction;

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
    final name = Text(entry.name, overflow: TextOverflow.ellipsis);
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.only(left: 14, right: 6),
        child: Row(
          children: [
            Icon(
              entry.isDirectory
                  ? Icons.folder_outlined
                  : Icons.insert_drive_file_outlined,
              size: 18,
              color: context.colors.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            if (context.isWide) ...[
              Expanded(child: name),
              SizedBox(
                width: 90,
                child: Text(size, style: small, textAlign: TextAlign.right),
              ),
              const SizedBox(width: 24),
              SizedBox(width: 130, child: Text(modified, style: small)),
            ] else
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
            PopupMenuButton<_FileAction>(
              tooltip: 'Actions for ${entry.name}',
              padding: EdgeInsets.zero,
              iconSize: 18,
              icon: const Icon(Icons.more_vert),
              onSelected: onAction,
              itemBuilder: (_) => [
                if (!entry.isDirectory) ...const [
                  PopupMenuItem(value: _FileAction.view, child: Text('View')),
                  PopupMenuItem(
                    value: _FileAction.download,
                    child: Text('Download'),
                  ),
                ],
                const PopupMenuItem(
                  value: _FileAction.rename,
                  child: Text('Rename'),
                ),
                const PopupMenuItem(
                  value: _FileAction.delete,
                  child: Text('Delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Transfer extends StatelessWidget {
  const _Transfer({required this.entry});

  final ActivityEntry entry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    child: Row(
      children: [
        const SizedBox.square(
          dimension: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            '${entry.tool == 'upload' ? 'Uploading' : 'Downloading'} '
            '${entry.arguments['remote_path']}',
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );
}

class _TextView extends StatelessWidget {
  const _TextView({required this.path, required this.content});

  final String path;
  final Future<String> content;

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 900),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                Expanded(child: SelectableText(path, style: monospace)),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: FutureBuilder(
              future: content,
              builder: (context, snapshot) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SelectableText(
                    snapshot.data ?? snapshot.error?.toString() ?? 'Loading',
                    style: monospace,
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
