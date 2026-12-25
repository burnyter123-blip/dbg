import 'package:flutter/material.dart';

import '../core/backend.dart';
import '../rescue/rescue.dart';
import 'icons.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The open network shares in [records], and a line that opens another one.
List<Widget> shareLines(
  List<RescueRecord>? records, {
  required void Function(RescueRecord share) onShare,
  required VoidCallback onOpen,
}) => [
  for (final share in records?.of('share') ?? const <RescueRecord>[])
    LineButton(
      icon: Lucide.network,
      title: share[0],
      subtitle: share[3] == 'lost' ? 'Does not answer' : share[2],
      onTap: () => onShare(share),
    ),
  LineButton(
    icon: Lucide.network,
    title: 'Network share',
    subtitle: 'Open a folder of another PC or a NAS',
    onTap: onOpen,
  ),
];

/// Signs in to a share on the PC. Gives its address, or null when cancelled.
Future<String?> openShare(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const _ShareDialog());

/// The password is in its text field until it is sent, and nowhere else.
class _ShareDialog extends StatefulWidget {
  const _ShareDialog();

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  final _address = TextEditingController(text: '//');
  final _user = TextEditingController();
  final _password = TextEditingController();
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
    for (final field in [_address, _user, _password]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _open() async {
    final address = _address.text.trim();
    if (_isBusy) return;
    if (!RegExp(r'^(//[^/\s]+/.+|[^/:\s]+:/.*)$').hasMatch(address)) {
      return setState(() => _problem = 'Write it as //server/share.');
    }
    final password = _password.text;
    _password.clear();
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await AppScope.read(
        context,
      ).rescue.openShare(address, _user.text.trim(), password);
      if (mounted) Navigator.pop(context, address);
    } on BackendException catch (exception) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = exception.message;
      });
    }
  }

  Widget _field(
    TextEditingController text,
    String hint, {
    bool isPassword = false,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextField(
      controller: text,
      enabled: !_isBusy,
      autofocus: text == _address,
      obscureText: isPassword,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      keyboardType: keyboard,
      textInputAction: isPassword ? null : TextInputAction.next,
      style: context.text.bodyLarge,
      decoration: InputDecoration(hintText: hint),
      onSubmitted: isPassword ? (_) => _open() : null,
    ),
  );

  @override
  Widget build(BuildContext context) => AppDialog(
    title: 'Network share',
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Write it as //server/share. Many shares need no name and no '
          'password.',
          style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
        ),
        const SizedBox(height: 6),
        _field(_address, 'Address', keyboard: TextInputType.url),
        _field(_user, 'Name'),
        _field(_password, 'Password', isPassword: true),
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
            'The password is not stored, and the assistant does not see it. The '
            'share stays open for all tools, also for the assistant, until the PC '
            'restarts.',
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
        child: _isBusy ? const Busy() : const FitText('Open'),
      ),
    ],
  );
}
