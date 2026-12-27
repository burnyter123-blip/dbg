import 'dart:math';

import 'package:flutter/material.dart';

import '../app_state.dart';
import 'frame.dart';
import 'hid_input.dart';
import 'icons.dart';
import 'keyboard_picker.dart';
import 'keyboard_input.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'touchpad.dart';
import 'widgets.dart';

class InputPage extends StatefulWidget {
  const InputPage({super.key, required this.isVisible});

  final bool isVisible;

  @override
  State<InputPage> createState() => _InputPageState();
}

class _InputPageState extends State<InputPage> {
  late final _sender = HidSender(
    AppScope.read(context).backend,
    onProblem: (message) {
      if (mounted) showMessage(context, message);
    },
  );
  late final KeyboardModel _keyboard;
  final _captureFocus = FocusNode(debugLabel: 'keyboard capture');

  final _padKey = GlobalKey();

  static const _keysHeight = 224.0;
  static const _gap = 14.0;
  static const _smallestPad = 140.0;

  @override
  void initState() {
    super.initState();
    _keyboard = KeyboardModel(_sender);
  }

  @override
  void didUpdateWidget(InputPage old) {
    super.didUpdateWidget(old);
    if (!widget.isVisible && _captureFocus.hasFocus) _captureFocus.unfocus();
  }

  @override
  void dispose() {
    _captureFocus.dispose();
    _keyboard.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.phase != LinkPhase.connected) {
      return const NoAgent(page: AppPage.input);
    }
    return PageFrame(
      page: AppPage.input,
      action: RoundButton(
        icon: Lucide.keyboard,
        tooltip: 'Keyboard settings',
        onPressed: () => _openSettings(state),
      ),
      bottom: context.isWide
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TypeLine(model: _keyboard),
            ),
      child: KeyCapture(
        focusNode: _captureFocus,
        sender: _sender,
        child: context.isWide
            ? _buildWide(context, state)
            : LayoutBuilder(builder: _buildNarrow),
      ),
    );
  }

  Widget _buildNarrow(BuildContext context, BoxConstraints size) {
    final padding =
        context.edges(vertical: 0) + const EdgeInsets.fromLTRB(16, 12, 16, 16);
    final height = size.maxHeight - padding.vertical;
    final pad = _buildPad(context);
    final keys = KeyPad(model: _keyboard);
    final left = height - _keysHeight - _gap;
    if (left < _smallestPad && size.maxWidth >= 560) {
      return SingleChildScrollView(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SizedBox(height: max(_smallestPad, height), child: pad),
            ),
            const SizedBox(width: _gap),
            Expanded(child: keys),
          ],
        ),
      );
    }
    final isTyping = View.of(context).viewInsets.bottom > 0;
    return SingleChildScrollView(
      physics: onlyWhenLonger,
      reverse: isTyping,
      padding: padding,
      child: Column(
        children: [
          if (left >= _smallestPad || !isTyping) ...[
            SizedBox(height: max(_smallestPad, left), child: pad),
            const SizedBox(height: _gap),
          ],
          keys,
        ],
      ),
    );
  }

  Widget _buildPad(BuildContext context) => ListenableBuilder(
    key: _padKey,
    listenable: _captureFocus,
    builder: (context, _) => Touchpad(
      sender: _sender,
      notice: _captureFocus.hasPrimaryFocus && !context.isWide
          ? _CaptureNotice(_captureFocus)
          : null,
    ),
  );

  Widget _buildWide(BuildContext context, AppState state) => LayoutBuilder(
    builder: (context, size) {
      final keyboard = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TypeLine(model: _keyboard),
          const SizedBox(height: 10),
          const Align(alignment: Alignment.centerLeft, child: KeyboardButton()),
          const SizedBox(height: 22),
          AllKeys(model: _keyboard),
          const SizedBox(height: 28),
          _Capture(focusNode: _captureFocus),
          if (state.isSimulated) ...[
            const SizedBox(height: 28),
            const _SimulatorLog(),
          ],
        ],
      );
      final pad = SizedBox(height: 420, child: _buildPad(context));
      return SingleChildScrollView(
        padding:
            context.edges(vertical: 24) +
            EdgeInsets.symmetric(horizontal: context.gutter),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: size.maxWidth < 760
                ? Column(children: [pad, const SizedBox(height: 28), keyboard])
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: keyboard),
                      const SizedBox(width: 32),
                      Expanded(child: pad),
                    ],
                  ),
          ),
        ),
      );
    },
  );

  Future<void> _openSettings(AppState state) async {
    final captures = await showSheet<bool>(
      context,
      title: 'Keyboard',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Heading('Layout of the PC'),
          const KeyboardLine(),
          Heading(context.isPhone ? 'Attached keyboard' : 'This keyboard'),
          Inset(
            child: Text(
              'Send the keys of ${_keyboardOf(context)} to the PC as you '
              'press them.',
              style: context.text.bodyMedium,
            ),
          ),
          Inset(
            top: 14,
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const FitText('Send my keys'),
            ),
          ),
          if (state.isSimulated) const Inset(top: 24, child: _SimulatorLog()),
        ],
      ),
    );
    if (captures ?? false) _captureFocus.requestFocus();
  }
}

String _keyboardOf(BuildContext context) => context.isPhone
    ? 'a keyboard attached to this phone'
    : 'the keyboard on this computer';

String _activeCapture(BuildContext context) => context.isPhone
    ? 'Every key of the keyboard attached to this phone goes to the PC. Press '
          'the right Ctrl key or the button to stop.'
    : 'Every key goes to the PC. Press the right Ctrl key to stop. Shortcuts '
          'of this desktop still work here and not there.';

class _Capture extends StatelessWidget {
  const _Capture({required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: focusNode,
    builder: (context, _) {
      final isActive = focusNode.hasPrimaryFocus;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isActive
                ? _activeCapture(context)
                : 'Send the keys of ${_keyboardOf(context)} to the PC as you '
                      'press them.',
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 12),
          ExcludeFocus(
            child: Pill(
              label: isActive ? 'Stop sending keys' : 'Send my keys',
              isMain: isActive,
              onPressed: isActive ? focusNode.unfocus : focusNode.requestFocus,
            ),
          ),
        ],
      );
    },
  );
}

class _CaptureNotice extends StatelessWidget {
  const _CaptureNotice(this.focusNode);

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Text(
            _activeCapture(context),
            textAlign: TextAlign.center,
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 10),
          ExcludeFocus(
            child: Pill(
              label: 'Stop sending keys',
              isMain: true,
              onPressed: focusNode.unfocus,
            ),
          ),
        ],
      ),
    ),
  );
}

class _SimulatorLog extends StatelessWidget {
  const _SimulatorLog();

  @override
  Widget build(BuildContext context) {
    final log = AppScope.of(context).simulatorLog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'What the simulated device received',
          style: context.text.bodySmall,
        ),
        const SizedBox(height: 6),
        SelectableText(
          log.isEmpty ? 'Nothing yet' : log.reversed.take(12).join('\n'),
          style: monospace.copyWith(fontSize: 12.5, color: context.palette.ink),
        ),
      ],
    );
  }
}
