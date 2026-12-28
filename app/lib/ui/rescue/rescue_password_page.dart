import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../icons.dart';
import '../logos.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'rescue_parts.dart';
import 'rescue_secrets.dart';
import 'rescue_tool.dart';

class RescuePasswordPage extends StatefulWidget {
  const RescuePasswordPage({super.key});

  @override
  State<RescuePasswordPage> createState() => _RescuePasswordPageState();
}

class _RescuePasswordPageState extends RescueToolState<RescuePasswordPage> {
  RescueRecord? _account;
  String? _mistake;

  final _new = TextEditingController();
  final _repeat = TextEditingController();
  var _isSecret = false;

  late final _platform = AppScope.read(context).platform;

  @override
  RescueKind get kind => RescueKind.password;

  @override
  Object? get step => (_account?[0], _account?[1]);

  @override
  void dispose() {
    _showSecret(false);
    _new.dispose();
    _repeat.dispose();
    super.dispose();
  }

  void _showSecret(bool on) {
    if (_isSecret == on) return;
    _isSecret = on;
    _platform.setSecret(on).ignore();
  }

  void _forgetPassword() {
    _new.clear();
    _repeat.clear();
    _mistake = null;
    _showSecret(false);
  }

  @override
  void begin() {
    _account = null;
    _forgetPassword();
    ask('rescue-passwd find');
  }

  void _choose(RescueRecord account) {
    _account = account;
    _forgetPassword();
    _showSecret(account[3] == 'linux');
    ask(Rescue.command(['rescue-passwd', 'plan', account[0], account[1]]));
  }

  Future<void> _unlock(String device) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => SecretDialog(
        title: 'Unlock the disk',
        text:
            'A BitLocker recovery key or password, a LUKS passphrase or a '
            'FileVault password.',
        fields: const [('Key', '')],
        hint:
            'The key is not stored. The assistant does not see it, but '
            'can read the disk until the PC restarts.',
        action: 'Unlock',
        problemOf: (texts) => texts[0].isEmpty ? 'Type the key.' : null,
        onAction: (texts) async {
          await rescue.unlockVolume(device, texts[0]);
          return true;
        },
      ),
    );
    if (done == true && mounted) setState(begin);
  }

  Future<void> _reset(RescueRecord account, String question) async {
    final isLinux = account[3] == 'linux';
    final password = _new.text;
    if (isLinux) {
      if (password.isEmpty) {
        return setState(() => _mistake = 'Type a new password.');
      }
      if (password != _repeat.text) {
        return setState(() => _mistake = 'The two passwords are not the same.');
      }
    }
    final sure = await confirm(
      context,
      title: question,
      text: 'This writes to the disk of the PC.',
      action: isLinux ? 'Reset' : 'Clear',
    );
    if (!sure || !mounted) return;
    _forgetPassword();
    await onPc(context, rescue.resetPassword(account[0], account[1], password));
  }

  @override
  List<Widget> buildStep() => switch (_account) {
    final account? => _plan(account),
    null => _accounts(),
  };

  List<Widget> _accounts() => buildChoices(
    title: module.title,
    text: module.about,
    busy: 'Looking for accounts',
    none: all('system').isEmpty
        ? 'No Windows or Linux was found on a readable disk.'
        : null,
    choices: [
      for (final system in all('system')) ...[
        Heading(system[1]),
        Inset(bottom: 2, child: Text(system[3], style: context.text.bodySmall)),
        for (final account in all('account'))
          if (account[0] == system[0])
            LineButton(
              icon: account[3] == 'windows'
                  ? logos['windows']!
                  : Lucide.hardDrive,
              title: account[1],
              subtitle: account[2],
              onTap: () => setState(() => _choose(account)),
            ),
      ],
      for (final note in all('note'))
        LineButton(
          icon: Lucide.lock,
          title: 'Unlock an encrypted disk',
          subtitle: note[1],
          onTap: () => _unlock(note[0]),
        ),
    ],
    again: begin,
  );

  List<Widget> _plan(RescueRecord account) {
    final back = QuietButton('Back', () => setState(begin), top: 10);
    final noPlan = buildWithoutPlan(
      title: account[1],
      busy: 'Looking at the account',
      refusal: 'This account cannot be reset here',
      needed: 'step',
      back: back,
    );
    if (noPlan != null) return noPlan;
    final plan = records!;
    final isLinux = account[3] == 'linux';
    return [
      PageIntro(title: account[1], text: 'This is what will be done:'),
      NumberedSteps(plan.texts('step')),
      ...notesOf(plan, top: 16),
      ...warningsOf(plan, top: 16),
      if (isLinux) ...[
        const SizedBox(height: 20),
        SecretField(_new, 'New password', isFirst: true),
        SecretField(_repeat, 'Repeat the password', isLast: true),
        const Remark('The assistant does not see the new password.', top: 10),
      ],
      if (_mistake case final mistake?)
        Inset(top: 14, child: SecretProblem(mistake)),
      StepButton(
        isLinux ? 'Reset password' : 'Clear password',
        () => _reset(account, plan.newest('confirm')![0]),
        top: 24,
      ),
      back,
    ];
  }

  @override
  List<Widget> buildRun(RescueJob job) {
    final records = job.records;
    final (title, text) = job.isRunning
        ? ('Resetting', 'Do not switch off the PC now.')
        : switch (records.newest('ready')) {
            final ready? => ('Done', ready[0]),
            null => (
              'The reset did not work',
              records.newest('error')?[0] ?? 'It ended without a reason.',
            ),
          };
    return [
      PageIntro(title: title, text: text),
      NumberedSteps.of(job),
      if (job.isRunning && records.newest('step') == null)
        Waiting(module.busy, top: 20),
      if (!job.isRunning) buildDone(),
    ];
  }
}
