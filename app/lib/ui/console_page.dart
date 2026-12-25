import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'systems_page.dart';
import 'theme.dart';
import 'widgets.dart';

const keyboardLayouts = {'de': 'German', 'us': 'US'};

/// Keys that show the desktop of the PC again. Which console it is on differs.
class DesktopKeys extends StatelessWidget {
  const DesktopKeys({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Heading('Show the desktop of the PC again'),
      Inset(
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final console in const [1, 2, 7])
              Pill(
                label: 'Ctrl+Alt+F$console',
                onPressed: () => guarded(
                  context,
                  AppScope.read(context).backend.operate('inject_hid', {
                    'keys': ['ctrl', 'alt', 'f$console'],
                  }),
                ),
              ),
          ],
        ),
      ),
      Inset(
        top: 8,
        child: Text(
          'It is behind one of these. Without a desktop, all of them only '
          'show text.',
          style: context.text.bodySmall,
        ),
      ),
    ],
  );
}

enum _Step { open, look, signIn, wait }

/// Signs in on a text console of the PC and starts the agent there.
///
/// The password is in the text field until it is typed, and in [_password]
/// until this attempt is over. It goes nowhere but to the dongle.
class ConsolePage extends StatefulWidget {
  const ConsolePage({super.key, required this.isVisible});

  final bool isVisible;

  @override
  State<ConsolePage> createState() => _ConsolePageState();
}

class _ConsolePageState extends State<ConsolePage> {
  /// systemd keeps this one free for a login.
  static const _usualConsole = 6;

  /// How long an attempt can take, with a prompt for the password in it.
  static const _attempt = Duration(minutes: 3);

  final _userField = TextEditingController();
  final _passwordField = TextEditingController();
  String? _password;
  Timer? _end;

  var _step = _Step.open;
  int _console = _usualConsole;

  /// A prompt or an error of an earlier try may still be there.
  final _used = <int>{};
  bool _isBusy = false;
  String? _problem;
  bool _isSecret = false;
  late AppState _state;

  @override
  void didUpdateWidget(ConsolePage old) {
    super.didUpdateWidget(old);
    if (old.isVisible && !widget.isVisible) _reset();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = AppScope.of(context);
    if (_state.agent != null) _forget();
  }

  @override
  void dispose() {
    _forget();
    _userField.dispose();
    _passwordField.dispose();
    super.dispose();
  }

  void _forget() {
    _end?.cancel();
    _password = null;
    _passwordField.clear();
    _setSecret(false);
  }

  void _reset() {
    _forget();
    _userField.clear();
    _step = _Step.open;
    _console = _usualConsole;
    _problem = null;
  }

  void _setSecret(bool isSecret) {
    if (isSecret == _isSecret) return;
    _isSecret = isSecret;
    _state.platform.setSecret(isSecret).ignore();
  }

  void _go(_Step step) {
    if (step != _Step.wait) _forget();
    _setSecret(step == _Step.signIn);
    setState(() {
      _step = step;
      _problem = null;
    });
  }

  /// Goes on to [next] if the dongle has typed what [method] is about.
  Future<void> _type(
    String method,
    Map<String, Object?> params,
    _Step next,
  ) async {
    context.thud();
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    String? problem;
    try {
      await _state.backend.call(method, params);
    } on BackendException catch (exception) {
      problem = exception.message;
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    if (!widget.isVisible) return;
    if (problem == null) return _go(next);
    if (_step == _Step.signIn) _forget();
    _setSecret(_step == _Step.signIn);
    setState(() => _problem = problem);
  }

  Future<void> _open(int console) {
    final again = !_used.add(console);
    setState(() => _console = console);
    return _type('console_open', {
      'console': console,
      if (again) 'again': true,
    }, _Step.look);
  }

  Future<void> _signIn() async {
    if (_isBusy || _userField.text.isEmpty || _passwordField.text.isEmpty) {
      return;
    }
    final password = _password = _passwordField.text;
    _passwordField.clear();
    _end?.cancel();
    _end = Timer(_attempt, () => setState(_forget));
    FocusManager.instance.primaryFocus?.unfocus();
    await _type('console_sign_in', {
      'user': _userField.text.trim(),
      'password': password,
    }, _Step.wait);
  }

  Future<void> _useOtherLayout(String layout) async {
    final result = await guarded(
      context,
      _state.backend.operate('set_layout', {'layout': layout}),
    );
    if (result != null && mounted) await _open(_console);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final status = state.status;
    return PageFrame(
      page: AppPage.console,
      bar: barWithBack(context, AppPage.console),
      child: PageScroll(
        key: ValueKey((_step, state.agent == null)),
        maxWidth: 460,
        children: [
          if (state.agent != null)
            ..._buildDone(context)
          else if (status == null)
            const Inset(child: Note('The dongle does not answer.'))
          else
            ...switch (_step) {
              _Step.open => _buildOpen(context, state, status),
              _Step.look => _buildLook(context, status),
              _Step.signIn => _buildSignIn(context, status),
              _Step.wait => _buildWait(context, state),
            },
          if (_problem case final problem? when state.agent == null)
            Inset(top: 14, child: Note('The dongle refused: $problem')),
        ],
      ),
    );
  }

  Widget _button(String label, VoidCallback onPressed) => FilledButton(
    onPressed: _isBusy ? null : onPressed,
    child: _isBusy
        ? const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Busy(),
              SizedBox(width: 10),
              Flexible(child: FitText('Typing')),
            ],
          )
        : FitText(label),
  );

  List<Widget> _buildOpen(
    BuildContext context,
    AppState state,
    DeviceStatus status,
  ) => [
    const PageIntro(
      title: 'Open a console',
      text:
          'The dongle switches the PC to a text console that is most likely '
          'free. You then sign in there with a user name and a password. A '
          'desktop keeps running behind it.',
    ),
    const Heading('Keyboard layout', top: 30),
    Inset(
      child: Segments(
        options: keyboardLayouts,
        selected: status.layout,
        onSelected: (layout) => guarded(
          context,
          state.backend.operate('set_layout', {'layout': layout}),
        ),
      ),
    ),
    const Heading('Console'),
    Inset(
      bottom: 26,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Choice(
          tooltip: 'Console',
          value: _console,
          options: {
            for (final number in const [6, 5, 4, 3, 2, 1])
              number: 'Console $number, Ctrl+Alt+F$number',
          },
          onChanged: (console) => setState(() => _console = console),
        ),
      ),
    ),
    Inset(child: _button('Open console $_console', () => _open(_console))),
  ];

  List<Widget> _buildLook(BuildContext context, DeviceStatus status) {
    // The same keys with the wrong layout.
    final (other, wrong) = status.layout == 'de'
        ? ('us', 'zy&')
        : ('de', 'zy-');
    final next = _console > 1 ? _console - 1 : _usualConsole;
    Widget line(
      String shown,
      String meaning,
      IconData icon,
      VoidCallback onTap,
    ) => LineButton(
      icon: icon,
      title: shown,
      subtitle: meaning,
      wraps: true,
      onTap: _isBusy ? null : onTap,
    );
    return [
      const PageIntro(
        title: 'Look at the PC',
        text:
            'It should show a login prompt on a new console, and the dongle '
            'has typed three characters there. What does the last line end '
            'with?',
      ),
      const SizedBox(height: 18),
      line(
        'login: yz/',
        'Right. Go on with the user name.',
        Lucide.circleCheck,
        () => _go(_Step.signIn),
      ),
      line(
        'login: $wrong',
        'The PC has the layout ${keyboardLayouts[other]}. Switch to it and '
            'look again.',
        Lucide.keyboard,
        () => _useOtherLayout(other),
      ),
      line(
        'Something else, without “login:”',
        'Somebody may be signed in there, and a password would be readable. '
            'Open console $next instead.',
        Lucide.circleX,
        () => _open(next),
      ),
      line(
        'The picture has not changed',
        'Try console $next.',
        Lucide.monitor,
        () => _open(next),
      ),
      if (_isBusy)
        const Inset(
          top: 14,
          child: Row(children: [Busy(), SizedBox(width: 10), Text('Typing')]),
        ),
    ];
  }

  List<Widget> _buildSignIn(BuildContext context, DeviceStatus status) => [
    PageIntro(
      title: 'Sign in',
      text:
          'For a user of the PC who may use sudo or doas, or for root. The '
          'dongle types it on console $_console.',
    ),
    const SizedBox(height: 26),
    Inset(
      bottom: 10,
      child: TextField(
        controller: _userField,
        enabled: !_isBusy,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        autofillHints: null,
        textInputAction: TextInputAction.next,
        style: context.text.bodyLarge,
        decoration: const InputDecoration(hintText: 'User name'),
      ),
    ),
    Inset(
      child: TextField(
        controller: _passwordField,
        enabled: !_isBusy,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        autofillHints: null,
        style: context.text.bodyLarge,
        decoration: const InputDecoration(hintText: 'Password'),
        onSubmitted: (_) => _signIn(),
      ),
    ),
    Inset(
      top: 10,
      bottom: 22,
      child: Text(
        'Keyboard layout: ${keyboardLayouts[status.layout]}. The app forgets '
        'the password when this is over. It is not stored, and the assistant does '
        'not see it.',
        style: context.text.bodySmall,
      ),
    ),
    Inset(child: _button('Sign in and start the agent', _signIn)),
  ];

  List<Widget> _buildWait(BuildContext context, AppState state) => [
    const PageIntro(
      title: 'Look at the PC again',
      text:
          'The command is typed. Most PCs now ask for the password once more, '
          'to allow administrator rights.',
    ),
    const SizedBox(height: 26),
    Inset(
      child: _password == null
          ? const Note(
              'The app has forgotten the password by now. Sign in again if '
              'the PC still asks for it.',
              isProblem: false,
            )
          : _button(
              'The PC asks for the password again',
              () => _type('console_password', {
                'password': _password,
              }, _Step.wait),
            ),
    ),
    Inset(
      top: 18,
      child: Row(
        children: [
          const Busy(),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              state.agentIsConnecting
                  ? 'The agent is starting. This can take a few seconds.'
                  : 'Waiting for the agent.',
              style: context.text.bodyLarge,
            ),
          ),
        ],
      ),
    ),
    const Heading('Does the PC show something else?', top: 34),
    for (final (title, text) in const [
      (
        '“Login incorrect”',
        'The user name or the password is wrong. Try again.',
      ),
      (
        '“not in the sudoers file” or “not permitted”',
        'This user may not do it. Sign in as another one, or as root.',
      ),
      (
        'It asks for the password of root',
        'There is no sudo. Sign in as root instead.',
      ),
      (
        '“Can’t find LABEL=RDBG” or “No such file”',
        'The PC does not see the drive of the dongle. Check that it is the '
            'drive “agent”, and plug the dongle in again.',
      ),
    ])
      LineButton(
        title: title,
        subtitle: text,
        wraps: true,
        onTap: _isBusy ? null : () => _open(_console),
      ),
    const DesktopKeys(),
  ];

  List<Widget> _buildDone(BuildContext context) => [
    const PageIntro(
      title: 'The agent runs',
      text:
          'It is visible on the console and ends with Ctrl+C there, or when '
          'the dongle is unplugged. The PC then closes the drive and signs '
          'out by itself.',
    ),
    const SizedBox(height: 26),
    Inset(
      child: FilledButton(
        onPressed: () => context.pages.jump(AppPage.first),
        child: const FitText('Go on'),
      ),
    ),
    const DesktopKeys(),
  ];
}
