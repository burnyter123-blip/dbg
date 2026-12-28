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
  late RescueRecord _account;
  String? _mistake;

  final _new = TextEditingController();
  final _repeat = TextEditingController();
  var _isSecret = false;

  late final _platform = AppScope.read(context).platform;

  @override
  RescueKind get kind => RescueKind.password;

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
    _forgetPassword();
    show(_accounts, command: 'rescue-passwd find');
  }

  void _choose(RescueRecord account) {
    _account = account;
    _forgetPassword();
    _showSecret(account[3] == 'linux');
    show(
      _plan,
      command: Rescue.command([
        'rescue-passwd',
        'plan',
        account[0],
        account[1],
      ]),
    );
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
    if (done == true && mounted) begin();
  }

  bool get _isLinux => _account[3] == 'linux';

  Future<void> _reset(String question) async {
    final account = _account;
    final isLinux = _isLinux;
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
            buildChoice(
              account,
              () => _choose(account),
              icon: account[3] == 'windows'
                  ? logos['windows']!
                  : Lucide.hardDrive,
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
  );

  List<Widget> _plan() => buildPlan(
    title: _account[1],
    busy: 'Looking at the account',
    refusal: 'This account cannot be reset here',
    needed: 'step',
    back: QuietButton('Back', begin, top: 10),
    plan: (plan) => [
      PageIntro(title: _account[1], text: 'This is what will be done:'),
      NumberedSteps(plan.texts('step')),
      ...notesOf(plan, top: 16),
      ...warningsOf(plan, top: 16),
      if (_isLinux) ...[
        const SizedBox(height: 20),
        Inset(child: SecretField(_new, 'New password', isFirst: true)),
        Inset(child: SecretField(_repeat, 'Repeat the password', isLast: true)),
        const Remark('The assistant does not see the new password.', top: 10),
      ],
      if (_mistake case final mistake?)
        Inset(top: 14, child: SecretProblem(mistake)),
      StepButton(
        _isLinux ? 'Reset password' : 'Clear password',
        () => _reset(plan.newest('confirm')![0]),
        top: 24,
      ),
    ],
  );

  @override
  List<Widget> buildRun(RescueJob job) => buildSteps(
    job,
    intro: job.isRunning
        ? ('Resetting', 'Do not switch off the PC now.')
        : switch (job.records.newest('ready')) {
            final ready? => ('Done', ready[0]),
            null => (
              'The reset did not work',
              failureOf(job, 'It ended without a reason.'),
            ),
          },
  );
}
