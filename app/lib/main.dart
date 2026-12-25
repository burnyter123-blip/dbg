import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'app_state.dart';
import 'core/native.dart';
import 'core/rust_core.dart';
import 'link/simulated_link.dart';
import 'platform/platform_services.dart';
import 'settings.dart';
import 'ui/contrast.dart';
import 'ui/scope.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/window_frame.dart';
import 'usb/android_usb.dart';
import 'usb/card_native.dart';
import 'usb/card_session.dart';
import 'usb/dongle_update.dart';
import 'usb/firmware.dart';
import 'usb/flasher.dart';
import 'usb/flasher_native.dart';
import 'usb/linux_usb.dart';
import 'usb/usb.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  _addFontLicences();
  final native = NativeLibrary.bundled();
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
    dongleUpdate: _dongleUpdate(native),
    claudeEndpoint: claudeEndpoint == null ? null : Uri.parse(claudeEndpoint),
  );
  runApp(RdbgApp(state: state));
}

DongleUpdate? _dongleUpdate(NativeLibrary native) {
  final flasher = FlasherNative(native.library);
  final card = CardNative(native.library);
  final UsbDongles usb;
  switch (Platform.operatingSystem) {
    case 'linux':
      usb = LinuxDongles(flasher);
    case 'android':
      usb = AndroidDongles();
    default:
      return null;
  }
  return DongleUpdate(
    usb,
    FirmwareSource(http.Client()),
    (port) => Flasher(flasher, port),
    makeCard: (port) => CardSession(card, port),
  )..start();
}

void _addFontLicences() => LicenseRegistry.addLicense(() async* {
  for (final font in ['Geist', 'Lucide', 'Logos']) {
    final text = await rootBundle.loadString('assets/fonts/$font-LICENSE.txt');
    yield LicenseEntryWithLineBreaks([font], text);
  }
});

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
      builder: (context, child) => SystemContrast(
        child: Builder(
          builder: (context) {
            final brightness = Theme.of(context).brightness;
            final style = brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: style.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarContrastEnforced: false,
                systemNavigationBarIconBrightness:
                    style.statusBarIconBrightness,
              ),
              child: Theme(
                data: buildTheme(
                  brightness,
                  touch: state.platform.isPhone || !context.isWide,
                  contrast: MediaQuery.highContrastOf(context),
                ),
                child: WindowFrame(child: child!),
              ),
            );
          },
        ),
      ),
      home: const Shell(),
    ),
  );
}
