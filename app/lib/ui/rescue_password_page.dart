import 'dart:async';

import 'package:flutter/material.dart';

import '../core/backend.dart';
import '../rescue/rescue.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_parts.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// Resets the password of a Windows or Linux account: which system and account,
/// what will be done, a new password (or, for Windows, clearing it), and only
/// after a question the reset itself. The assistant never does this and never sees the
/// new password.
class RescuePasswordPage extends StatefulWidget {
  const RescuePasswordPage({super.key});

  @override
  State<RescuePasswordPage> createState() => _RescuePasswordPageState();
}

class _RescuePasswordPageState extends State<RescuePasswordPage> {
  String? _boot;

  /// What the PC said: the systems and accounts, or the plan for [_account].
  List<RescueRecord>? _records;
  String? _problem;
  int _request = 0;
  RescueRecord? _account;

  final _new = TextEditingController();
  final _repeat = TextEditingController();
  var _secret = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rescue = AppScope.of(context).rescue;
    if (!rescue.isReady || rescue.boot == _boot) return;
    _boot = rescue.boot;
    _find();
  }

  @override
  void dispose() {
    _showSecret(false);
    _new.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Rescue get _rescue => AppScope.read(context).rescue;

  /// A password is on the screen, so screenshots and the live view are held.
  void _showSecret(bool on) {
    if (_secret == on) return;
    _secret = on;
    AppScope.read(context).platform.setSecret(on).ignore();
  }

  Future<void> _ask(RescueRecord? account, String command) async {
    final request = ++_request;
    _account = account;
    _records = null;
    _problem = null;
    _new.clear();
    _repeat.clear();
    _showSecret(account != null && account[3] == 'linux');
    try {
      final (:records, code: _) = await _rescue.run(command);
      if (!mounted || request != _request) return;
      setState(() => _records = records);
    } on BackendException catch (exception) {
      if (!mounted || request != _request) return;
      setState(() => _problem = exception.message);
    }
  }

  void _find() {
    _showSecret(false);
    unawaited(_ask(null, 'rescue-passwd find'));
  }

  void _choose(RescueRecord account) => unawaited(
    _ask(
      account,
      'rescue-passwd plan ${Rescue.quote(account[0])} ${Rescue.quote(account[1])}',
    ),
  );

  Future<void> _unlock(String device) async {
    final done = await _unlockDialog(context, device);
    if (done == true && mounted) setState(_find);
  }

  Future<void> _reset(
    RescueModule module,
    RescueRecord account,
    String confirmText,
  ) async {
    final isLinux = account[3] == 'linux';
    final password = _new.text;
    if (isLinux) {
      if (password.isEmpty) {
        return setState(() => _problem = 'Type a new password.');
      }
      if (password != _repeat.text) {
        return setState(() => _problem = 'The two passwords are not the same.');
      }
    }
    final sure = await confirm(
      context,
      title: confirmText,
      text: isLinux
          ? 'The assistant does not see the new password. It writes to the disk of the PC.'
          : 'The assistant does not do this. It writes to the disk of the PC.',
      action: isLinux ? 'Reset' : 'Clear',
    );
    if (!sure || !mounted) return;
    _new.clear();
    _repeat.clear();
    _showSecret(false);
    await onPc(
      context,
      _rescue.resetPassword(account[0], account[1], password),
    );
  }

  @override
  Widget build(BuildContext context) => RescueFrame(
    page: AppPage.rescuePassword,
    builder: (context) {
      final rescue = AppScope.of(context).rescue;
      final module = rescue.ofKind(RescueKind.password);
      if (module == null) {
        return const Missing(
          text: 'This rescue system does not reset passwords.',
        );
      }
      final job = rescue.shown(module);
      final account = _account;
      return PageScroll(
        key: ValueKey((job?.run, account?[0], account?[1])),
        children: job != null
            ? _run(module, job)
            : account != null
            ? _plan(module, account)
            : _accounts(module),
      );
    },
  );

  List<Widget> _accounts(RescueModule module) {
    final records = _records;
    final systems = records?.of('system').toList();
    return [
      PageIntro(title: module.title, text: module.about),
      if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
      const SizedBox(height: 12),
      if (systems == null && _problem == null)
        const BusyLine('Looking for accounts')
      else if (systems != null && systems.isEmpty && _problem == null)
        const QuietLine('No Windows or Linux was found on a readable disk.'),
      for (final system in systems ?? const <RescueRecord>[]) ...[
        Heading(system[1]),
        if (system[3].isNotEmpty)
          Inset(
            bottom: 2,
            child: Text(system[3], style: context.text.bodySmall),
          ),
        for (final account in records!.of('account'))
          if (account[0] == system[0])
            LineButton(
              icon: account[3] == 'windows' ? Lucide.grid2x2 : Lucide.hardDrive,
              title: account[1],
              subtitle: account[2],
              onTap: () => setState(() => _choose(account)),
            ),
      ],
      for (final note in records?.of('note') ?? const <RescueRecord>[])
        LineButton(
          icon: Lucide.lock,
          title: 'Unlock an encrypted disk',
          subtitle: note[1].isNotEmpty ? note[1] : note[0],
          onTap: () => _unlock(note[0]),
        ),
      if (systems != null || _problem != null)
        LookAgain(onPressed: () => setState(_find)),
    ];
  }

  List<Widget> _plan(RescueModule module, RescueRecord account) {
    final records = _records;
    final back = Inset(
      top: 10,
      child: OutlinedButton(
        onPressed: () => setState(_find),
        child: const FitText('Back'),
      ),
    );
    if (records == null && _problem == null) {
      return [
        PageIntro(title: account[1]),
        const BusyLine('Looking at the account'),
      ];
    }
    final refused = records?.newest('error');
    final steps = [...?records?.of('step').map((step) => step[0])];
    if (refused != null || steps.isEmpty) {
      return [
        PageIntro(
          title: 'This account cannot be reset here',
          text:
              refused?[0] ??
              _problem ??
              'It could not be looked at. Nothing was changed.',
        ),
        const SizedBox(height: 14),
        back,
      ];
    }
    final isLinux = account[3] == 'linux';
    final confirmText =
        records!.newest('confirm')?[0] ??
        'Reset the password of ${account[1]}?';
    return [
      PageIntro(title: account[1], text: 'This is what will be done:'),
      NumberedSteps(steps),
      for (final note in records.of('note'))
        Inset(top: 16, child: Text(note[0], style: context.text.bodySmall)),
      for (final warning in records.of('warning'))
        Inset(top: 16, child: Note(warning[0])),
      if (isLinux) ...[
        const SizedBox(height: 20),
        _field(_new, 'New password'),
        _field(_repeat, 'Repeat the password'),
        Inset(
          top: 10,
          child: Text(
            'The assistant does not see the new password.',
            style: context.text.bodySmall,
          ),
        ),
      ],
      if (_problem case final problem?)
        Inset(
          top: 14,
          child: Text(
            problem,
            style: context.text.bodyMedium!.copyWith(
              color: context.palette.bad,
            ),
          ),
        ),
      Inset(
        top: 24,
        child: FilledButton(
          onPressed: () => _reset(module, account, confirmText),
          child: FitText(isLinux ? 'Reset password' : 'Clear password'),
        ),
      ),
      back,
    ];
  }

  Widget _field(TextEditingController controller, String hint) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextField(
      controller: controller,
      autofocus: controller == _new,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      style: context.text.bodyLarge,
      decoration: InputDecoration(hintText: hint),
      textInputAction: controller == _new
          ? TextInputAction.next
          : TextInputAction.done,
    ),
  );

  List<Widget> _run(RescueModule module, RescueJob job) {
    final records = job.records;
    final steps = [for (final step in records.of('step')) step[0]];
    final ready = records.newest('ready');
    final reason = records.newest('error') ?? records.newest('failed');
    final (title, text) = job.isRunning
        ? ('Resetting', 'Do not switch off the PC now.')
        : ready != null
        ? ('Done', ready[0])
        : (
            'The reset did not work',
            reason?[0] ?? 'It ended without a reason.',
          );
    return [
      PageIntro(title: title, text: text),
      NumberedSteps(
        steps,
        done: ready != null ? steps.length : steps.length - 1,
        current: job.isRunning
            ? const Padding(padding: EdgeInsets.only(top: 3), child: Busy())
            : Icon(
                Lucide.circleX,
                size: 20,
                color: context.palette.bad,
                semanticLabel: 'Failed',
              ),
      ),
      if (job.isRunning && steps.isEmpty) BusyLine(module.busy),
      if (!job.isRunning)
        Inset(
          top: 28,
          child: FilledButton(
            onPressed: () => setState(() {
              _rescue.putAway(module);
              _find();
            }),
            child: const FitText('Done'),
          ),
        ),
    ];
  }
}

/// Opens an encrypted disk with its key. The key is in its field until it is
/// sent, and nowhere else.
Future<bool?> _unlockDialog(BuildContext context, String device) =>
    showDialog<bool>(
      context: context,
      builder: (_) => _UnlockDialog(device: device),
    );

class _UnlockDialog extends StatefulWidget {
  const _UnlockDialog({required this.device});

  final String device;

  @override
  State<_UnlockDialog> createState() => _UnlockDialogState();
}

class _UnlockDialogState extends State<_UnlockDialog> {
  final _key = TextEditingController();
  var _isBusy = false;
  String? _problem;

  late final _platform = AppScope.read(context).platform;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _platform.setSecret(true).ignore();
  }

  @override
  void dispose() {
    _platform.setSecret(false).ignore();
    _key.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_isBusy) return;
    final key = _key.text;
    if (key.isEmpty) return setState(() => _problem = 'Type the key.');
    _key.clear();
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await AppScope.read(context).rescue.unlockVolume(widget.device, key);
      if (mounted) Navigator.pop(context, true);
    } on BackendException catch (exception) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = exception.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: 'Unlock the disk',
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Type the key of the disk: a BitLocker recovery key or password, a '
          'LUKS passphrase, or a FileVault password. Nothing is cracked.',
          style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextField(
            controller: _key,
            enabled: !_isBusy,
            autofocus: true,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            autofillHints: null,
            style: context.text.bodyLarge,
            decoration: const InputDecoration(hintText: 'Key'),
            onSubmitted: (_) => _open(),
          ),
        ),
        const SizedBox(height: 14),
        if (_problem case final problem?)
          Text(
            problem,
            style: context.text.bodyMedium!.copyWith(
              color: context.palette.bad,
            ),
          )
        else
          Text(
            'The key is not stored, and the assistant does not see it. The '
            'disk stays '
            'open for all tools until the PC restarts.',
            style: context.text.bodySmall,
          ),
      ],
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const FitText('Cancel'),
      ),
      FilledButton(
        onPressed: _isBusy ? null : _open,
        child: _isBusy ? const Busy() : const FitText('Unlock'),
      ),
    ],
  );
}
