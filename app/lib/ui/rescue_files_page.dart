import 'dart:async';

import 'package:flutter/material.dart';

import '../core/backend.dart';
import '../rescue/rescue.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_parts.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Step { volumes, folders, targets }

/// Copies files of a PC that does not start: from which volume, what, and to
/// where. The copy itself is a job of the PC, which goes on without this app.
class RescueFilesPage extends StatefulWidget {
  const RescueFilesPage({super.key});

  @override
  State<RescueFilesPage> createState() => _RescueFilesPageState();
}

class _RescueFilesPageState extends State<RescueFilesPage> {
  var _step = _Step.volumes;
  String? _boot;

  /// What the PC said last, for the step that is shown. Null while it is asked.
  List<RescueRecord>? _records;
  String? _problem;
  int _request = 0;

  RescueRecord? _volume;

  /// Where the volume is mounted, and the open folder in it.
  String _top = '';
  String _folder = '';

  /// Whole paths. What is in a folder goes with it.
  final _chosen = <String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rescue = AppScope.of(context).rescue;
    // After a short absence everything is still as it was.
    if (!rescue.isReady || rescue.boot == _boot) return;
    _boot = rescue.boot;
    _showVolumes();
  }

  Rescue get _rescue => AppScope.read(context).rescue;
  RescueModule get _module => _rescue.ofKind(RescueKind.files)!;

  /// Goes to [step] and asks the PC with [command] what to show there.
  Future<void> _ask(_Step step, List<String> command) async {
    final request = ++_request;
    _step = step;
    _records = null;
    _problem = null;
    try {
      final (:records, code: _) = await _rescue.run(
        command.map(Rescue.quote).join(' '),
      );
      if (!mounted || request != _request) return;
      setState(() {
        _records = records;
        _problem = records.newest('error')?[0];
      });
    } on BackendException catch (exception) {
      if (!mounted || request != _request) return;
      setState(() => _problem = exception.message);
    }
  }

  void _showVolumes() {
    _chosen.clear();
    unawaited(_ask(_Step.volumes, const ['rescue-files', 'volumes']));
  }

  void _showFolder(String folder) {
    _folder = folder;
    unawaited(_ask(_Step.folders, ['rescue-copy', '--list', folder]));
  }

  void _showTargets() =>
      unawaited(_ask(_Step.targets, ['rescue-files', 'targets', _volume![0]]));

  Future<void> _openVolume(RescueRecord volume) async {
    final all = _records;
    setState(() {
      _volume = volume;
      _records = null;
      _problem = null;
    });
    final request = ++_request;
    try {
      final (:records, code: _) = await _rescue.run(
        'rescue-files open ${Rescue.quote(volume[0])}',
      );
      if (!mounted || request != _request) return;
      final place = records.newest('place')?[0];
      setState(() {
        if (place == null) {
          _records = all;
          _problem =
              records.newest('error')?[0] ?? 'This volume cannot be opened.';
        } else {
          _top = place;
          _showFolder(place);
        }
      });
    } on BackendException catch (exception) {
      if (!mounted || request != _request) return;
      setState(() {
        _records = all;
        _problem = exception.message;
      });
    }
  }

  /// [path] itself, or a folder around it.
  String? _choiceFor(String path) => _chosen
      .where((chosen) => path == chosen || path.startsWith('$chosen/'))
      .firstOrNull;

  void _toggle(String path) => setState(() {
    context.tick();
    if (_choiceFor(path) != null) {
      _chosen.remove(path);
    } else {
      _chosen
        ..removeWhere((chosen) => chosen.startsWith('$path/'))
        ..add(path);
    }
  });

  Future<void> _copyTo(String target, String name) async {
    final sure = await confirm(
      context,
      title: 'Copy to $name?',
      text:
          'Everything goes into a new folder there, “Rescued files”. What is '
          'already on it stays as it is.',
      action: 'Copy',
    );
    if (!sure || !mounted) return;
    await onPc(
      context,
      _rescue.start(_module, [_volume![0], target, ..._chosen]),
    );
  }

  Future<void> _askShare() async {
    final address = await askText(
      context,
      title: 'Network share',
      note:
          'Write it as //server/share, or as server:/folder for NFS. If the '
          'share needs a password, start the copy on the screen of the PC: '
          'the app does not send passwords.',
      action: 'Go on',
      initial: '//',
      keyboard: TextInputType.url,
    );
    if (address == null || !mounted) return;
    if (!RegExp(r'^(//[^/\s]+/.+|[^/:\s]+:/.*)$').hasMatch(address)) {
      return showMessage(context, 'Write it as //server/share.');
    }
    await _copyTo(address, address);
  }

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final module = rescue.ofKind(RescueKind.files);
    final job = module == null ? null : rescue.shown(module);
    final chooses = job == null && _step == _Step.folders;
    return RescueFrame(
      page: AppPage.rescueFiles,
      bottom: chooses && _chosen.isNotEmpty
          ? Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: FilledButton(
                    onPressed: () => setState(_showTargets),
                    child: FitText(
                      _chosen.length == 1
                          ? 'Copy 1 item'
                          : 'Copy ${_chosen.length} items',
                    ),
                  ),
                ),
              ),
            )
          : null,
      builder: (context) {
        if (module == null) {
          return const Missing(text: 'This rescue system does not copy files.');
        }
        if (job != null) {
          return _Copy(module, job, onDone: () => setState(_showVolumes));
        }
        return PageScroll(
          key: ValueKey((_step, _folder)),
          children: switch (_step) {
            _Step.volumes => _volumes(module),
            _Step.folders => _folders(),
            _Step.targets => _targets(),
          },
        );
      },
    );
  }

  Widget _busy(String text) => Inset(
    top: 20,
    child: Row(
      children: [
        const Busy(),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: context.text.bodyLarge)),
      ],
    ),
  );

  Widget _quiet(String text) => Inset(
    top: 20,
    child: Text(
      text,
      style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
    ),
  );

  Widget _again(VoidCallback onPressed) => Inset(
    top: 20,
    child: Align(
      alignment: Alignment.centerLeft,
      child: Pill(
        icon: Lucide.refreshCw,
        label: 'Look again',
        onPressed: () => setState(onPressed),
      ),
    ),
  );

  List<Widget> _volumes(RescueModule module) {
    final volumes = _records?.of('volume').toList();
    final readable = [...?volumes?.where((volume) => volume[3] == 'readable')];
    final locked = [...?volumes?.where((volume) => volume[3] == 'locked')];
    return [
      PageIntro(title: module.title, text: module.about),
      if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
      const SizedBox(height: 12),
      if (volumes == null && _problem == null)
        _busy('Looking at the volumes')
      else if (volumes != null && readable.isEmpty)
        _quiet('No volume can be read here.'),
      for (final volume in readable)
        LineButton(
          icon: Lucide.hardDrive,
          title: volume[1],
          subtitle: volume[2],
          onTap: () => _openVolume(volume),
        ),
      for (final volume in locked)
        LineButton(
          icon: Lucide.lock,
          title: volume[1],
          subtitle: 'Locked, so its files cannot be read here',
          isMuted: true,
          trailing: null,
        ),
      if (volumes != null || _problem != null) _again(_showVolumes),
    ];
  }

  List<Widget> _folders() {
    final entries = [...?_records?.of('folder'), ...?_records?.of('file')];
    final isTop = _folder == _top;
    final where = isTop ? _volume![1] : _folder.split('/').last;
    return [
      PageIntro(title: where, text: 'Tick what should be copied.'),
      const SizedBox(height: 12),
      LineButton(
        icon: Lucide.arrowUp,
        title: isTop ? 'Another volume' : 'Up',
        trailing: null,
        onTap: () => setState(() {
          isTop
              ? _showVolumes()
              : _showFolder(_folder.substring(0, _folder.lastIndexOf('/')));
        }),
      ),
      if (_problem case final problem?)
        Inset(top: 12, child: Note(problem))
      else if (_records == null)
        _busy('Reading the folder')
      else if (entries.isEmpty)
        _quiet('This folder is empty.'),
      for (final entry in entries) _entry(entry),
    ];
  }

  Widget _entry(RescueRecord entry) {
    final path = '$_folder/${entry[0]}';
    final isFolder = entry.kind == 'folder';
    final choice = _choiceFor(path);
    return LineButton(
      icon: isFolder ? Lucide.folder : Lucide.file,
      title: entry[0].replaceAll(RegExp(r'\s'), ' '),
      subtitle: isFolder ? null : formatDiskSize(entry.number(1)),
      isSelected: choice != null,
      end: _Tick(
        name: entry[0],
        isOn: choice != null,
        // With the folder around it, it cannot be left out.
        onTap: choice != null && choice != path ? null : () => _toggle(path),
      ),
      onTap: () => isFolder
          ? setState(() => _showFolder(path))
          : choice != null && choice != path
          ? null
          : _toggle(path),
    );
  }

  List<Widget> _targets() {
    final targets = _records?.of('volume');
    return [
      const PageIntro(
        title: 'Where to?',
        text:
            'Plug a USB disk into the PC. The disks of the PC and the dongle '
            'are not offered.',
      ),
      if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
      const SizedBox(height: 12),
      if (_records == null && _problem == null) _busy('Looking for USB disks'),
      if (targets != null && targets.isEmpty) _quiet('There is no USB disk.'),
      for (final target in targets ?? const <RescueRecord>[])
        LineButton(
          icon: Lucide.usb,
          title: target[1],
          subtitle: target[2],
          onTap: () => _copyTo(target[0], target[1]),
        ),
      LineButton(
        icon: Lucide.network,
        title: 'Network share',
        subtitle: 'A folder of another PC or a NAS',
        onTap: _askShare,
      ),
      LineButton(
        icon: Lucide.arrowLeft,
        title: 'Back to the folders',
        trailing: null,
        onTap: () => setState(() => _showFolder(_folder)),
      ),
      if (_records != null || _problem != null) _again(_showTargets),
    ];
  }
}

/// The box of a file. Large enough for a finger, next to a line that opens.
class _Tick extends StatelessWidget {
  const _Tick({required this.name, required this.isOn, required this.onTap});

  final String name;
  final bool isOn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      checked: isOn,
      label: 'Copy $name',
      child: IconButton(
        onPressed: onTap,
        icon: Icon(
          isOn ? Lucide.squareCheck : Lucide.square,
          size: context.isTouch ? 22 : 18,
          color: onTap == null || !isOn
              ? context.palette.faint
              : context.palette.ink,
        ),
      ),
    ),
  );
}

/// A copy that runs, and then its result.
class _Copy extends StatelessWidget {
  const _Copy(this.module, this.job, {required this.onDone});

  final RescueModule module;
  final RescueJob job;
  final VoidCallback onDone;

  Future<void> _stop(BuildContext context) async {
    final rescue = AppScope.read(context).rescue;
    final sure = await confirm(
      context,
      title: 'Stop copying?',
      text: 'What has been copied stays on the target.',
      action: 'Stop',
      isDestructive: true,
    );
    if (sure && context.mounted && rescue.isRunning(module)) {
      await onPc(context, rescue.stop(module));
    }
  }

  /// Without the place where the PC has mounted the volume.
  static String _short(String path) =>
      path.replaceFirst(RegExp('^/run/rescue/[^/]+'), '');

  String _progress(double part, int total) {
    final done = job.records.newest('done')?.number(0) ?? 0;
    final took = job.elapsed.inSeconds;
    final left = part > 0.01 && took >= 5 ? took / part - took : null;
    return [
      '${formatDiskSize(done)} of ${formatDiskSize(total)}',
      if (left != null)
        left < 60
            ? 'less than a minute left'
            : left < 5400
            ? 'about ${(left / 60).round()} min left'
            : 'about ${(left / 3600).toStringAsFixed(1)} hours left',
    ].join(', ');
  }

  (String, String) _result() {
    final records = job.records;
    if (records.newest('error') case final error?) {
      return ('The copy did not finish', error[0]);
    }
    final stopped = records.newest('stopped');
    final end = records.newest('finished') ?? stopped;
    if (end == null) {
      return ('The copy did not finish', 'It ended before it began.');
    }
    final count = end.number(0);
    if (count == 0) {
      return (
        'Nothing was copied',
        stopped == null
            ? 'None of the files could be read.'
            : 'It was stopped before the first file was finished.',
      );
    }
    final folder = records.newest('folder')?[0] ?? 'Rescued files';
    return (
      count == 1 ? '1 file copied' : '$count files copied',
      [
        if (stopped != null) 'The copy was stopped.',
        count == 1
            ? 'It is in the folder “$folder” on the target.'
            : 'They are in the folder “$folder” on the target.',
        if (records.newest('ready') != null) 'A USB disk can be unplugged now.',
      ].join(' '),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final part = copiedPart(job);
    final total = job.records.newest('total')?.number(0) ?? 0;
    final isSaving =
        job.records.isNotEmpty && job.records.last.kind == 'writing';
    final (title, text) = !job.isRunning
        ? _result()
        : isSaving
        ? ('Saving', 'The last files go to the target. Keep it plugged in.')
        : part == null
        ? ('Counting the files', 'Large folders take a while.')
        : ('Copying', _progress(part, total));
    final name = _short(job.records.newest('done')?[2] ?? '');
    final skipped = job.records.of('skipped').toList();
    return PageScroll(
      children: [
        PageIntro(title: title, text: text),
        if (job.isRunning) ...[
          Inset(
            top: 24,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: isSaving ? 1 : part ?? 0,
                minHeight: 6,
                color: palette.main,
                backgroundColor: palette.fill,
                semanticsLabel: 'Copied',
              ),
            ),
          ),
          Inset(
            top: 10,
            child: Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall,
            ),
          ),
          Inset(
            top: 20,
            child: Text(
              'It goes on without this app, and the PC shows it too.',
              style: context.text.bodySmall,
            ),
          ),
          Inset(
            top: 20,
            child: OutlinedButton(
              onPressed: () => _stop(context),
              child: const FitText('Stop'),
            ),
          ),
        ] else
          Inset(
            top: 24,
            child: FilledButton(
              onPressed: () {
                AppScope.read(context).rescue.putAway(module);
                onDone();
              },
              child: const FitText('Done'),
            ),
          ),
        if (skipped.isNotEmpty)
          Heading(
            skipped.length == 1
                ? '1 file left out'
                : '${skipped.length} files left out',
            top: 32,
          ),
        for (final file in skipped.take(_mostSkipped))
          LineButton(
            icon: Lucide.circleAlert,
            title: _short(file[0]),
            subtitle: file[1],
            wraps: true,
            trailing: null,
          ),
        if (skipped.length > _mostSkipped)
          Inset(
            top: 8,
            child: Text(
              'and ${skipped.length - _mostSkipped} more',
              style: context.text.bodySmall,
            ),
          ),
      ],
    );
  }

  static const _mostSkipped = 100;
}
