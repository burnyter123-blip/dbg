import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../assistant/model_api.dart';
import '../assistant/plan.dart';
import '../assistant/providers.dart';
import '../settings.dart';
import 'model_picker.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// Lets the operator pick a provider, connect it and choose one of its models.
Future<void> addProvider(BuildContext context) async {
  final provider = await showSheet<Provider>(
    context,
    title: 'Add a provider',
    builder: (context) {
      final settings = AppScope.of(context).settings;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final provider in Provider.values)
            if (!settings.isConnected(provider))
              LineButton(
                title: provider.title,
                subtitle: provider.about == provider.title
                    ? null
                    : provider.about,
                onTap: () => Navigator.pop(context, provider),
              ),
        ],
      );
    },
  );
  if (provider == null || !context.mounted) return;
  final isConnected = await showDialog<bool>(
    context: context,
    builder: (_) => _SetupDialog(provider),
  );
  if (!(isConnected ?? false) || !context.mounted) return;
  final settings = AppScope.read(context).settings;
  if (settings.modelOf(provider) case final model?) {
    settings.choose(provider, model.id);
    showMessage(context, '${provider.title} is connected.');
  } else {
    await chooseModel(context);
  }
}

/// How a provider is connected, in a few words.
String describeConnection(Settings settings, Provider provider) =>
    provider.hasOwnAddress
    ? settings.addressOf(provider)!
    : switch (settings.methodOf(provider)) {
        SignInMethod.plan => 'Your ${provider.plan}',
        SignInMethod.key => 'API key',
      };

/// What is connected, and the way to end it.
Future<void> showProvider(BuildContext context, Provider provider) async {
  final state = AppScope.read(context);
  final usesPlan =
      provider == Provider.chatgpt &&
      state.settings.methodOf(provider) == SignInMethod.plan;
  await showDialog<void>(
    context: context,
    builder: (context) => AppDialog(
      title: provider.title,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Connected: ${describeConnection(state.settings, provider)}. If '
            'you disconnect it, this ${context.host} forgets the sign-in. '
            'Your chats stay.',
            style: context.text.bodyLarge!.copyWith(
              color: context.palette.mute,
            ),
          ),
          if (usesPlan)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Pill(
                label: 'Manage usage',
                onPressed: () => state.platform.openUrl(
                  Uri.parse('https://chatgpt.com/settings/usage'),
                ),
              ),
            ),
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: () {
            Navigator.pop(context);
            state.providers.disconnect(provider);
          },
          child: const FitText('Disconnect'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const FitText('Done'),
        ),
      ],
    ),
  );
}

class _SetupDialog extends StatefulWidget {
  const _SetupDialog(this.provider);

  final Provider provider;

  @override
  State<_SetupDialog> createState() => _SetupDialogState();
}

class _SetupDialogState extends State<_SetupDialog> {
  late var _method = widget.provider.plan == null
      ? SignInMethod.key
      : SignInMethod.plan;
  late final _address = TextEditingController(
    text: widget.provider.hasOwnAddress ? widget.provider.address : null,
  );
  final _key = TextEditingController();
  final _answer = TextEditingController();
  SignIn? _signIn;
  bool _isBusy = false;
  String? _problem;

  Provider get _provider => widget.provider;

  @override
  void initState() {
    super.initState();
    _address.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _signIn?.close().ignore();
    for (final field in [_address, _key, _answer]) {
      field.dispose();
    }
    super.dispose();
  }

  /// Runs [work] and closes the window if it succeeds.
  Future<void> _connect(Future<void> Function(AppState state) work) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await work(AppScope.read(context));
      if (mounted) Navigator.pop(context, true);
    } on AssistantException catch (problem) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = problem.message;
      });
    }
  }

  Future<void> _useKey() async {
    final key = _key.text.trim();
    final address = _provider.hasOwnAddress
        ? completeAddress(_address.text)
        : null;
    if (_provider.hasOwnAddress && address == null) {
      return setState(
        () => _problem = 'Write the address as http://computer:1234/v1.',
      );
    }
    if (!_provider.hasOwnAddress && key.isEmpty) {
      return setState(() => _problem = 'Paste your API key first.');
    }
    await _connect(
      (state) => state.providers.connectKey(
        _provider,
        key.isEmpty ? null : key,
        address: address,
      ),
    );
  }

  Future<void> _openBrowser() async {
    final state = AppScope.read(context);
    await _signIn?.close();
    final signIn = await state.providers.startSignIn(_provider);
    if (!mounted) return signIn.close();
    setState(() {
      _signIn = signIn;
      _problem = null;
    });
    unawaited(
      signIn.arrival.then((answer) {
        if (mounted && _signIn == signIn) _finish(answer);
      }),
    );
    try {
      await state.platform.openUrl(signIn.url);
    } on Object {
      await Clipboard.setData(ClipboardData(text: '${signIn.url}'));
      if (!mounted) return;
      setState(
        () => _problem =
            'The browser could not be opened. The address of the sign-in is '
            'copied: open it yourself.',
      );
    }
  }

  Future<void> _finish(String answer) async {
    final signIn = _signIn;
    if (signIn == null || answer.trim().isEmpty) return;
    await _connect(
      (state) => state.providers.connectPlan(_provider, signIn, answer),
    );
  }

  Widget _field(
    TextEditingController text,
    String hint, {
    bool isSecret = false,
    required VoidCallback onSubmitted,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      controller: text,
      enabled: !_isBusy,
      obscureText: isSecret,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      keyboardType: isSecret ? null : TextInputType.url,
      style: context.text.bodyLarge,
      decoration: InputDecoration(hintText: hint),
      onSubmitted: (_) => onSubmitted(),
    ),
  );

  List<Widget> _planFields() => [
    Text(
      _signIn == null
          ? 'The ${_provider.plan} you already pay for is used, within its '
                'limits. You sign in on the page of ${_provider.about}.'
          : _provider == Provider.claude
          ? 'Sign in in the browser and allow the access. Then copy the code '
                'that it shows, and paste it here.'
          : 'Sign in in the browser and allow the access. It continues here by '
                'itself. If it does not, paste the address that the browser '
                'ends on.',
      style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
    ),
    if (_signIn != null)
      _field(
        _answer,
        _provider == Provider.claude ? 'Code' : 'Address, http://127.0.0.1…',
        onSubmitted: () => _finish(_answer.text),
      ),
  ];

  List<Widget> _keyFields() {
    final address = _provider.hasOwnAddress
        ? completeAddress(_address.text)
        : null;
    final isOpen =
        address != null &&
        address.scheme == 'http' &&
        !const {'localhost', '127.0.0.1', '::1'}.contains(address.host);
    return [
      Text(
        _provider == Provider.ollama && context.isPhone
            ? 'Enter the address of the computer that runs Ollama. It has to '
                  'listen on the network, not only on itself.'
            : _provider.hasOwnAddress
            ? 'Enter the address of the server. A key is only needed if it '
                  'asks for one.'
            : 'Paste a key from the website of ${_provider.about}. You pay '
                  'there for what you use.',
        style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
      ),
      if (_provider.hasOwnAddress)
        _field(_address, 'http://computer:1234/v1', onSubmitted: _useKey),
      _field(
        _key,
        _provider.hasOwnAddress ? 'API key, if needed' : 'API key',
        isSecret: true,
        onSubmitted: _useKey,
      ),
      if (isOpen)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            'Without https, others in the network can read the key and your '
            'chats.',
            style: context.text.bodySmall,
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isPlan = _method == SignInMethod.plan;
    final (label, action) = !isPlan
        ? ('Connect', _useKey)
        : _signIn == null
        ? ('Continue with ${_provider.title}', _openBrowser)
        : ('Connect', () => _finish(_answer.text));
    return AppDialog(
      title: 'Connect ${_provider.title}',
      hasLongActions: isPlan && _signIn == null,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_provider.plan != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 16),
              child: Segments<SignInMethod>(
                options: const {
                  SignInMethod.plan: 'Subscription',
                  SignInMethod.key: 'API key',
                },
                selected: _method,
                onSelected: (method) => setState(() {
                  _method = method;
                  _problem = null;
                }),
              ),
            ),
          ...isPlan ? _planFields() : _keyFields(),
          if (_problem case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  problem,
                  style: context.text.bodyMedium!.copyWith(
                    color: context.palette.bad,
                  ),
                ),
              ),
            ),
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const FitText('Cancel'),
        ),
        FilledButton(
          onPressed: _isBusy ? null : action,
          child: _isBusy ? const Busy() : FitText(label),
        ),
      ],
    );
  }
}
