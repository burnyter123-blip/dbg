import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'core/native.dart';
import 'core/rust_core.dart';
import 'link/simulated_link.dart';
import 'platform/platform_services.dart';
import 'settings.dart';
import 'ui/common.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final native = NativeLibrary.bundled();
  // For trying the assistant against a mock, only next to the simulator. Android
  // apps have no environment, so there it is set with --dart-define.
  const built = String.fromEnvironment('RDBG_CLAUDE_ENDPOINT');
  final claudeEndpoint = native.hasSimulator
      ? Platform.environment['RDBG_CLAUDE_ENDPOINT'] ??
            (built.isEmpty ? null : built)
      : null;
  final state = AppState(
    backend: RustCore(native),
    settings: await Settings.load(SystemSecretStore()),
    platform: platformServices(),
    simulator: native.hasSimulator ? SimulatedTransport(native) : null,
    claudeEndpoint: claudeEndpoint == null ? null : Uri.parse(claudeEndpoint),
  );
  runApp(RdbgApp(state: state));
}

class RdbgApp extends StatelessWidget {
  const RdbgApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => AppScope(
    state: state,
    child: MaterialApp(
      title: 'rdbg',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light, touch: false),
      darkTheme: buildTheme(Brightness.dark, touch: false),
      builder: (context, child) {
        final brightness = Theme.of(context).brightness;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: brightness == Brightness.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          child: Theme(
            data: buildTheme(
              brightness,
              touch: state.platform.isPhone || !context.isWide,
            ),
            child: child!,
          ),
        );
      },
      home: const Home(),
    ),
  );
}
