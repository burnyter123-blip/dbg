import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/backend.dart';
import '../network.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key});

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  List<WifiNetwork>? _found;
  bool _isSearching = false;
  bool _wasEnabled = false;
  bool _isChanging = false;

  Backend get _backend => AppScope.read(context).backend;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final network = AppScope.of(context).status?.network;
    final isEnabled = network?.isEnabled ?? false;
    if (isEnabled && !_wasEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
    if (!isEnabled) _found = null;
    _wasEnabled = isEnabled;
  }

  Future<void> _search() async {
    if (_isSearching || !mounted) return;
    setState(() => _isSearching = true);
    final result = await guarded(context, _backend.call('scan_wifi'));
    if (!mounted) return;
    setState(() {
      _isSearching = false;
      if (result case {'networks': final List<Object?> networks}) {
        _found = [
          for (final network in networks)
            WifiNetwork.fromJson(network! as Map<String, Object?>),
        ];
      }
    });
  }

  Future<void> _turn(bool on) async {
    if (_isChanging) return;
    if (on) {
      final isSure = await confirm(
        context,
        title: 'Give the PC a network?',
        text:
            'The dongle becomes a network card for the PC and passes on the '
            'Wi-Fi that you choose.\n\n'
            'The agent goes on over this network, after a short break. '
            'Keyboard, mouse and the drive stay.\n\n'
            'Windows 11 and Linux know this card. Windows 10 has no driver '
            'for it.',
        action: 'Turn on',
      );
      if (!isSure || !mounted) return;
    }
    setState(() => _isChanging = true);
    await guarded(context, _backend.call('set_network', {'enabled': on}));
    if (mounted) setState(() => _isChanging = false);
  }

  Future<void> _join(String ssid, {String? password}) => guarded(
    context,
    _backend.call('join_wifi', {'ssid': ssid, 'password': ?password}),
  );

  Future<void> _forget(String ssid) async {
    await guarded(context, _backend.call('forget_wifi', {'ssid': ssid}));
    if (!mounted) return;
    setState(() {
      _found = [
        for (final network in _found ?? const <WifiNetwork>[])
          network.ssid == ssid
              ? WifiNetwork(
                  ssid: network.ssid,
                  signal: network.signal,
                  isSecured: network.isSecured,
                  isSaved: false,
                )
              : network,
      ];
    });
  }

  Future<void> _askPassword(String ssid) async {
    final password = await showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(ssid: ssid),
    );
    if (password != null && mounted) await _join(ssid, password: password);
  }

  Future<void> _addOther() async {
    final other = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _PasswordDialog(),
    );
    if (other == null || !mounted) return;
    final (ssid, password) = other;
    await _join(ssid, password: password.isEmpty ? null : password);
  }

  void _choose(WifiNetwork wifi, NetworkStatus network) {
    final isCurrent =
        wifi.ssid == network.ssid && network.state != NetworkState.failed;
    if (isCurrent || wifi.isSaved) {
      showSheet<void>(
        context,
        title: wifi.ssid,
        subtitle: isCurrent && network.state == NetworkState.online
            ? 'The dongle is in this Wi-Fi.'
            : 'The dongle knows the password of this Wi-Fi.',
        builder: (sheet) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isCurrent)
              LineButton(
                icon: Lucide.wifi,
                title: 'Join',
                trailing: null,
                onTap: () {
                  Navigator.pop(sheet);
                  _join(wifi.ssid);
                },
              ),
            if (wifi.isSecured)
              LineButton(
                icon: Lucide.keyRound,
                title: 'Enter another password',
                trailing: null,
                onTap: () {
                  Navigator.pop(sheet);
                  _askPassword(wifi.ssid);
                },
              ),
            LineButton(
              icon: Lucide.trash2,
              title: 'Forget',
              subtitle: 'The dongle deletes the password.',
              color: context.palette.bad,
              trailing: null,
              onTap: () {
                Navigator.pop(sheet);
                _forget(wifi.ssid);
              },
            ),
          ],
        ),
      );
    } else if (wifi.isSecured) {
      _askPassword(wifi.ssid);
    } else {
      _join(wifi.ssid);
    }
  }

  Future<void> _changeAddresses(NetworkStatus network) async {
    final settings = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _AddressDialog(network),
    );
    if (settings == null || !mounted) return;
    await guarded(context, _backend.call('set_network', settings));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.phase != LinkPhase.connected) {
      return const NoAgent(page: AppPage.network);
    }
    final network = state.status?.network;
    return PageFrame(
      page: AppPage.network,
      child: PageScroll(
        maxWidth: 520,
        children: network == null
            ? const [
                Inset(
                  child: Note(
                    'The firmware of this dongle cannot do this yet. Write '
                    'the current firmware to it.',
                    isProblem: false,
                  ),
                ),
              ]
            : [
                _Switch(
                  isOn: network.isEnabled,
                  onChanged: _isChanging ? null : _turn,
                ),
                if (network.isEnabled) ...[
                  _Connection(
                    network: network,
                    onRetry: network.ssid == null
                        ? null
                        : () => _askPassword(network.ssid!),
                  ),
                  _Networks(
                    network: network,
                    found: _found,
                    isSearching: _isSearching,
                    onChoose: (wifi) => _choose(wifi, network),
                    onForget: _forget,
                    onOther: _addOther,
                    onSearch: _search,
                  ),
                ],
                const Heading('Addresses for the PC'),
                Fact('The dongle', '${network.address}/${network.prefix}'),
                Fact(
                  'The PC',
                  network.handsOutAddresses
                      ? 'Gets one of '
                            '${addressRange(network.address, network.prefix)} '
                            'from the dongle'
                      : 'Has to be set by hand',
                ),
                Fact(
                  'Name server',
                  network.dns.isEmpty ? 'The one of the Wi-Fi' : network.dns,
                ),
                Inset(
                  top: 14,
                  child: OutlinedButton(
                    onPressed: () => _changeAddresses(network),
                    child: const FitText('Change the addresses'),
                  ),
                ),
                Inset(
                  top: 18,
                  child: Text(
                    'The dongle keeps the passwords of up to four Wi-Fi '
                    'networks, and gets them only over Bluetooth. After it '
                    'was unplugged, the network is off again.',
                    textAlign: TextAlign.center,
                    style: context.text.bodySmall,
                  ),
                ),
              ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({required this.isOn, required this.onChanged});

  final bool isOn;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: LineButton(
      icon: isOn ? Lucide.wifi : Lucide.wifiOff,
      title: 'Give the PC a network',
      subtitle: 'The dongle joins a Wi-Fi and is a network card for the PC.',
      wraps: true,
      onTap: onChanged == null ? null : () => onChanged!(!isOn),
      end: Switch(value: isOn, onChanged: onChanged),
    ),
  );
}

class SignalBars extends StatelessWidget {
  const SignalBars(this.signal, {super.key, this.color});

  final int signal;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final bars = signalBars(signal);
    final ink = color ?? context.palette.ink;
    return Semantics(
      label: '${signalWords(signal)} signal',
      child: SizedBox(
        width: 18,
        height: 16,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 2,
          children: [
            for (var bar = 1; bar <= 4; bar++)
              Expanded(
                child: Container(
                  height: 4.0 * bar,
                  decoration: BoxDecoration(
                    color: bar <= bars ? ink : context.palette.line,
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Connection extends StatelessWidget {
  const _Connection({required this.network, required this.onRetry});

  final NetworkStatus network;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final name = network.ssid ?? 'the Wi-Fi';
    return switch (network.state) {
      NetworkState.off => const SizedBox.shrink(),
      NetworkState.idle => const Inset(
        top: 8,
        child: Note(
          'The PC has its network card, but no internet yet. Choose a Wi-Fi '
          'for the dongle.',
          isProblem: false,
        ),
      ),
      NetworkState.joining => Inset(
        top: 8,
        child: Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
            decoration: BoxDecoration(
              color: context.palette.fill,
              borderRadius: BorderRadius.circular(16),
              border: context.palette.outline,
            ),
            child: Row(
              children: [
                const Busy(),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Joining $name ...',
                    style: context.text.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      NetworkState.online => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Heading('Connection', top: 16),
          Fact('Wi-Fi', name, color: context.palette.good),
          if (network.signal case final signal?)
            Fact('Signal', '${signalWords(signal)}, $signal dBm'),
          if (network.uplink case final uplink?)
            Fact('The dongle there', uplink),
        ],
      ),
      NetworkState.failed => Inset(
        top: 8,
        child: Note(
          '${network.problem ?? 'The dongle could not join.'} '
                  '${network.ssid == null ? '' : '($name)'}'
              .trim(),
          action: onRetry == null
              ? null
              : Pill(label: 'Enter the password again', onPressed: onRetry),
        ),
      ),
    };
  }
}

class _Networks extends StatelessWidget {
  const _Networks({
    required this.network,
    required this.found,
    required this.isSearching,
    required this.onChoose,
    required this.onForget,
    required this.onOther,
    required this.onSearch,
  });

  final NetworkStatus network;
  final List<WifiNetwork>? found;
  final bool isSearching;
  final ValueChanged<WifiNetwork> onChoose;
  final ValueChanged<String> onForget;
  final VoidCallback onOther;
  final VoidCallback onSearch;

  String? _words(WifiNetwork wifi) {
    final isCurrent = wifi.ssid == network.ssid;
    if (isCurrent && network.state == NetworkState.online) return 'Connected';
    if (isCurrent && network.state == NetworkState.joining) return 'Joining';
    if (wifi.isSaved) return 'Saved';
    return wifi.isSecured ? null : 'Open, without password';
  }

  @override
  Widget build(BuildContext context) {
    final found = this.found;
    final names = {
      for (final wifi in found ?? const <WifiNetwork>[]) wifi.ssid,
    };
    final away = found == null
        ? const <String>[]
        : [
            for (final ssid in network.saved)
              if (!names.contains(ssid)) ssid,
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Heading('Wi-Fi that the dongle sees')),
            Padding(
              padding: EdgeInsets.only(top: 14, right: context.gutter - 6),
              child: isSearching && found != null
                  ? const Padding(padding: EdgeInsets.all(9), child: Busy())
                  : RoundButton(
                      icon: Lucide.refreshCw,
                      tooltip: 'Search again',
                      onPressed: isSearching ? null : onSearch,
                    ),
            ),
          ],
        ),
        if (found == null)
          Inset(
            top: 6,
            bottom: 6,
            child: Row(
              children: [
                if (isSearching) ...[const Busy(), const SizedBox(width: 12)],
                Expanded(
                  child: Text(
                    isSearching ? 'Searching ...' : 'The search did not work.',
                    style: context.text.bodyMedium!.copyWith(
                      color: context.palette.mute,
                    ),
                  ),
                ),
                if (!isSearching)
                  Pill(label: 'Search again', onPressed: onSearch),
              ],
            ),
          )
        else if (found.isEmpty)
          Inset(
            top: 6,
            bottom: 6,
            child: Text(
              'No Wi-Fi in reach. The dongle only sees 2.4 GHz networks.',
              style: context.text.bodyMedium!.copyWith(
                color: context.palette.mute,
              ),
            ),
          ),
        for (final wifi in found ?? const <WifiNetwork>[])
          LineButton(
            leading: SignalBars(wifi.signal),
            title: wifi.ssid,
            subtitle: _words(wifi),
            isSelected:
                wifi.ssid == network.ssid &&
                network.state == NetworkState.online,
            end: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 10,
              children: [
                if (wifi.ssid == network.ssid &&
                    network.state == NetworkState.online)
                  Icon(Lucide.check, size: 18, color: context.palette.good),
                if (wifi.isSecured)
                  Semantics(
                    label: 'With password',
                    child: Icon(
                      Lucide.lock,
                      size: 15,
                      color: context.palette.faint,
                    ),
                  ),
                const SizedBox(width: 6),
              ],
            ),
            onTap: () => onChoose(wifi),
          ),
        LineButton(
          icon: Lucide.plus,
          title: 'Other network',
          subtitle: 'For a Wi-Fi that hides its name',
          onTap: onOther,
        ),
        if (away.isNotEmpty) ...[
          const Heading('Saved, but not in reach'),
          for (final ssid in away)
            LineButton(
              icon: Lucide.wifiOff,
              title: ssid,
              isMuted: true,
              end: Pill(
                icon: Lucide.trash2,
                tooltip: 'Forget $ssid',
                onPressed: () => onForget(ssid),
              ),
            ),
        ],
      ],
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({this.ssid});

  final String? ssid;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  static const _shortestPassword = 8;
  static const _longestName = 32;

  final _name = TextEditingController();
  final _password = TextEditingController();
  bool _isShown = false;

  bool get _isOther => widget.ssid == null;

  bool get _isComplete {
    final length = _password.text.length;
    return _isOther
        ? _name.text.isNotEmpty && (length == 0 || length >= _shortestPassword)
        : length >= _shortestPassword;
  }

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_isComplete) return;
    Navigator.pop<Object>(
      context,
      _isOther ? (_name.text, _password.text) : _password.text,
    );
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: _isOther ? 'Other network' : widget.ssid,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _isOther
              ? 'The name must match exactly, with capital letters. Leave '
                    'the password empty if the Wi-Fi has none.'
              : 'The password goes to the dongle over Bluetooth, and the '
                    'dongle keeps it.',
          style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
        ),
        const SizedBox(height: 16),
        if (_isOther) ...[
          TextField(
            controller: _name,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: _longestName,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            style: context.text.bodyLarge,
            decoration: const InputDecoration(
              hintText: 'Name of the Wi-Fi',
              counterText: '',
            ),
            textInputAction: TextInputAction.next,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
        ],
        TextField(
          controller: _password,
          autofocus: !_isOther,
          obscureText: !_isShown,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          autofillHints: null,
          keyboardType: TextInputType.visiblePassword,
          style: context.text.bodyLarge,
          decoration: InputDecoration(
            hintText: 'Password',
            suffixIcon: IconButton(
              icon: Icon(_isShown ? Lucide.eyeOff : Lucide.eye, size: 18),
              tooltip: _isShown ? 'Hide the password' : 'Show the password',
              onPressed: () => setState(() => _isShown = !_isShown),
            ),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 8),
        Text(
          'At least $_shortestPassword characters.',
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
        onPressed: _isComplete ? _submit : null,
        child: const FitText('Join'),
      ),
    ],
  );
}

class _AddressDialog extends StatefulWidget {
  const _AddressDialog(this.network);

  final NetworkStatus network;

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  late final _address = TextEditingController(text: widget.network.address);
  late final _prefix = TextEditingController(text: '${widget.network.prefix}');
  late final _dns = TextEditingController(text: widget.network.dns);
  late bool _handsOut = widget.network.handsOutAddresses;

  @override
  void dispose() {
    _address.dispose();
    _prefix.dispose();
    _dns.dispose();
    super.dispose();
  }

  String? get _prefixProblem => checkPrefix(_prefix.text.trim());
  String? get _addressProblem => _prefixProblem == null
      ? checkAddress(_address.text.trim(), int.parse(_prefix.text.trim()))
      : checkAddress(_address.text.trim(), 24);
  String? get _dnsProblem => checkDns(_dns.text.trim());

  bool get _isValid =>
      _prefixProblem == null && _addressProblem == null && _dnsProblem == null;

  void _save() {
    if (!_isValid) return;
    Navigator.pop(context, <String, Object?>{
      'address': _address.text.trim(),
      'prefix': int.parse(_prefix.text.trim()),
      'dhcp': _handsOut,
      'dns': _dns.text.trim(),
    });
  }

  Widget _field(
    String name,
    TextEditingController controller, {
    required String hint,
    required String? problem,
    String? help,
    bool isNumber = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: context.text.bodySmall),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: isNumber
              ? TextInputType.number
              : const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          style: context.text.bodyLarge,
          decoration: InputDecoration(hintText: hint),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _save(),
        ),
        if (problem ?? help case final text?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              text,
              style: context.text.bodySmall!.copyWith(
                color: problem == null ? null : context.palette.bad,
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => AppDialog(
    title: 'Addresses for the PC',
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'The dongle and the PC form a small network of their own. Change '
          'it when the PC expects certain addresses, or when the Wi-Fi uses '
          'the same ones.',
          style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
        ),
        const SizedBox(height: 18),
        _field(
          'Address of the dongle, which is the gateway of the PC',
          _address,
          hint: '10.87.162.1',
          problem: _addressProblem,
        ),
        _field(
          'Length of the network part',
          _prefix,
          hint: '24',
          problem: _prefixProblem,
          help: '24 is the usual 255.255.255.0.',
          isNumber: true,
        ),
        MergeSemantics(
          child: InkWell(
            onTap: () => setState(() => _handsOut = !_handsOut),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Give the PC an address',
                          style: context.text.titleSmall,
                        ),
                        Text(
                          _handsOut
                              ? 'The dongle hands one out (DHCP).'
                              : 'Off: set address, gateway and name server '
                                    'at the PC by hand.',
                          style: context.text.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Switch(
                    value: _handsOut,
                    onChanged: (on) => setState(() => _handsOut = on),
                  ),
                ],
              ),
            ),
          ),
        ),
        _field(
          'Name server (DNS) that the PC is told',
          _dns,
          hint: 'The one of the Wi-Fi',
          problem: _dnsProblem,
          help: 'Leave it empty to pass on the one of the Wi-Fi.',
        ),
      ],
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const FitText('Cancel'),
      ),
      FilledButton(
        onPressed: _isValid ? _save : null,
        child: const FitText('Save'),
      ),
    ],
  );
}
