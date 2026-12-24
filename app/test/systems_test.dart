import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/app_state.dart';
import 'package:rdbg_app/catalog.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/link/device_link.dart';
import 'package:rdbg_app/main.dart';
import 'package:rdbg_app/settings.dart';
import 'package:rdbg_app/ui/logos.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_backend.dart';

class _Link implements DeviceLink {
  final _closed = Completer<void>();

  @override
  int get payload => 244;
  @override
  Stream<Uint8List> get control => const Stream.empty();
  @override
  Stream<Uint8List> get data => const Stream.empty();
  @override
  Future<void> get closed => _closed.future;
  @override
  Future<void> close() async => _closed.complete();
  @override
  Future<void> startData() async {}
  @override
  Future<void> writeControl(Uint8List bytes) async {}
  @override
  Future<void> writeData(Uint8List bytes) async {}
}

class _Bluetooth extends NoBluetooth {
  @override
  Stream<List<FoundDevice>> scan() async* {
    yield const [FoundDevice(id: '1', name: 'rdbg-1234', signal: -60)];
  }

  @override
  Future<DeviceLink> connect(FoundDevice device) async => _Link();
}

const _status = {
  'os': 'linux',
  'layout': 'de',
  'agent_connected': false,
  'msc_image': 'agent',
  'firmware': '0.1.0',
  'sd_present': true,
};
const _agent = {
  'name': 'server',
  'os': 'linux',
  'os_version': 'Debian GNU/Linux 13',
  'arch': 'x86_64',
  'user': 'root',
  'elevated': true,
  'shells': ['bash'],
  'agent_version': '0.1.0',
  'session': 'one',
};
const _password = 'Hunter-2 "x"';

void main() {
  late FakeBackend backend;
  late AppState state;
  late FakePlatform platform;

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(360, 700),
    bool isPhone = true,
    double textScale = 1,
    List<String> systems = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'systems': systems});
    backend = FakeBackend({'call_tool': (_) => 'done'});
    platform = FakePlatform(isPhone: isPhone, bluetooth: _Bluetooth());
    state = AppState(
      backend: backend,
      settings: await Settings.load(MemorySecretStore()),
      platform: platform,
    );
    await tester.pumpWidget(RdbgApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('rdbg-1234'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    backend.emit({'event': 'device', 'status': _status});
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text).hitTestable().evaluate().isEmpty
        ? find.text(text).last
        : find.text(text).hitTestable().last;
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
    await tester.pump();
    await tester.tap(target);
    // An indicator that moves never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  test('the catalog of the core is complete for the app', () async {
    final json = await FakeBackend().call('catalog') as Map<String, Object?>;
    final catalog = Catalog.fromJson(json);
    final linux = catalog.systems.where((system) => !system.isWindows);
    expect(linux.length, greaterThan(25));
    for (final system in catalog.systems) {
      expect(catalog.families.keys, contains(system.family));
      if (system.logo case final logo?) {
        expect([...logos.keys, 'windows', 'terminal'], contains(logo));
      }
    }
    expect(catalog.search('mint').first.id, 'linux-mint');
    expect(catalog.search('  KDE fedora ').first.id, 'fedora-kde');
    expect(catalog.search('server').map((s) => s.id), contains('bare-linux'));
    expect(catalog.search('beos'), isEmpty);
    expect(catalog.find('ubuntu')!.asksForDesktop, false);
    expect(catalog.find('other-linux')!.asksForDesktop, true);
  });

  testWidgets('nothing is typed before the system is chosen', (tester) async {
    await start(tester);
    expect(backend.sent('choose_system'), isEmpty);
    expect(find.text('Start as administrator'), findsNothing);
    await tap(tester, 'Choose the system');
    expect(find.text('Last used'), findsNothing);
    await tap(tester, 'Ubuntu');
    expect(backend.sent('choose_system'), [
      {'system': 'ubuntu'},
    ]);
    expect(find.text('GNOME').hitTestable(), findsOne);
    await tap(tester, 'Start as administrator');
    expect(backend.sent('call_tool').last['arguments'], {
      'system': 'ubuntu',
      'admin': true,
    });
  });

  testWidgets('the desktop is asked for where it matters', (tester) async {
    await start(tester, systems: ['ubuntu', 'gone-system']);
    expect(backend.sent('choose_system').single, {'system': 'ubuntu'});
    await tap(tester, 'Ubuntu');
    expect(find.text('Last used'), findsOne);
    await tester.enterText(find.byType(TextField), 'atomic');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Which desktop?'), findsOne);
    await tap(tester, 'Sway');
    expect(backend.sent('choose_system').last, {
      'system': 'fedora-atomic',
      'desktop': 'sway',
    });
    expect(state.settings.systems, [
      ('fedora-atomic', 'sway'),
      ('ubuntu', null),
      ('gone-system', null),
    ]);
    await tap(tester, 'Start');
    expect(backend.sent('call_tool').last['arguments'], {
      'system': 'fedora-atomic',
      'desktop': 'sway',
      'admin': false,
    });
  });

  testWidgets('a search without a result leads to other Linux', (tester) async {
    await start(tester);
    await tap(tester, 'Choose the system');
    await tester.enterText(find.byType(TextField), 'hannah montana');
    await tester.pumpAndSettle();
    await tap(tester, 'Other Linux');
    await tap(tester, 'Xfce');
    expect(state.choice!.start.id, 'xfce');
    expect(state.settings.systems, [('other-linux', 'xfce')]);
  });

  testWidgets('the help leads to a system', (tester) async {
    await start(tester);
    await tap(tester, 'Choose the system');
    await tap(tester, 'Not sure?');
    await tap(tester, 'Only text, and no mouse pointer');
    expect(state.choice!.system.id, 'bare-linux');
    expect(find.text('Sign in on a console'), findsOne);
    expect(find.text('Start as administrator'), findsNothing);
  });

  group('on a console', () {
    Future<void> open(WidgetTester tester) async {
      await start(tester, systems: ['bare-linux']);
      await tap(tester, 'Sign in on a console');
      await tap(tester, 'Open console 6');
    }

    Future<void> signIn(WidgetTester tester) async {
      await tap(tester, 'login: yz/');
      await tester.enterText(find.byType(TextField).first, 'maria');
      await tester.enterText(find.byType(TextField).last, _password);
      await tap(tester, 'Sign in and start the agent');
    }

    /// Where the password may not be.
    void expectNoTrace(WidgetTester tester) {
      expect(find.textContaining('Hunter', skipOffstage: false), findsNothing);
      for (final entry in state.activity) {
        expect('${entry.arguments} ${entry.result}', isNot(contains('Hunter')));
      }
      for (final (method, params) in backend.requests) {
        if (method == 'console_sign_in' || method == 'console_password') {
          continue;
        }
        expect('$params', isNot(contains('Hunter')));
      }
      expect(state.problem ?? '', isNot(contains('Hunter')));
    }

    testWidgets('the operator signs in and the agent starts', (tester) async {
      await open(tester);
      expect(backend.sent('console_open'), [
        {'console': 6},
      ]);
      expect(platform.isSecret, false);
      await tap(tester, 'login: yz/');
      expect(platform.isSecret, true);
      final field = tester.widget<TextField>(find.byType(TextField).last);
      expect(field.obscureText, true);
      expect(field.enableSuggestions, false);
      expect(field.autocorrect, false);
      expect(field.enableIMEPersonalizedLearning, false);
      expect(field.autofillHints, null);
      await tap(tester, 'Sign in and start the agent');
      expect(backend.sent('console_sign_in'), isEmpty);
      await tester.enterText(find.byType(TextField).first, 'maria');
      await tester.enterText(find.byType(TextField).last, _password);
      await tap(tester, 'Sign in and start the agent');
      expect(backend.sent('console_sign_in'), [
        {'user': 'maria', 'password': _password},
      ]);
      expect(platform.isSecret, false);
      expectNoTrace(tester);

      // Never by itself.
      await tester.pump(const Duration(seconds: 60));
      expect(backend.sent('console_password'), isEmpty);
      await tap(tester, 'The PC asks for the password again');
      expect(backend.sent('console_password'), [
        {'password': _password},
      ]);

      backend.emit({
        'event': 'device',
        'status': {..._status, 'agent_connected': true},
      });
      backend.emit({'event': 'agent', 'agent': _agent});
      await tester.pumpAndSettle();
      expect(find.text('The agent runs'), findsOne);
      await tap(tester, 'Ctrl+Alt+F1');
      expect(backend.sent('call_tool').last['arguments'], {
        'keys': ['ctrl', 'alt', 'f1'],
      });
      expectNoTrace(tester);
      await tap(tester, 'Go on');
      expect(find.text('server'), findsWidgets);
    });

    testWidgets('the password is forgotten after a while', (tester) async {
      await open(tester);
      await signIn(tester);
      expect(find.text('The PC asks for the password again'), findsOne);
      await tester.pump(const Duration(minutes: 3));
      await tester.pump();
      expect(find.text('The PC asks for the password again'), findsNothing);
      expect(find.textContaining('forgotten the password'), findsOne);
    });

    testWidgets('leaving the page forgets everything', (tester) async {
      await open(tester);
      await tap(tester, 'login: yz/');
      await tester.enterText(find.byType(TextField).first, 'maria');
      await tester.enterText(find.byType(TextField).last, _password);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(platform.isSecret, false);
      expect(find.textContaining('maria', skipOffstage: false), findsNothing);
      expectNoTrace(tester);
      await tap(tester, 'Sign in on a console');
      expect(find.text('Open console 6'), findsOne);
    });

    testWidgets('the wrong layout is found before a password is typed', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'login: zy&');
      expect(backend.sent('call_tool').last, {
        'source': 'operator',
        'name': 'set_layout',
        'arguments': {'layout': 'us'},
      });
      expect(backend.sent('console_open').last, {'console': 6, 'again': true});
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('an open shell leads to another console', (tester) async {
      await open(tester);
      await tap(tester, 'Something else, without “login:”');
      expect(backend.sent('console_open').last, {'console': 5});
      expect(find.text('Look at the PC'), findsOne);
    });

    testWidgets('a failure begins again and needs the password anew', (
      tester,
    ) async {
      await open(tester);
      await signIn(tester);
      await tap(tester, '“Login incorrect”');
      expect(backend.sent('console_open').last, {'console': 6, 'again': true});
      await tap(tester, 'login: yz/');
      final field = tester.widget<TextField>(find.byType(TextField).last);
      expect(field.controller!.text, isEmpty);
    });

    testWidgets('a refusal of the dongle is shown', (tester) async {
      await open(tester);
      backend.answers['console_sign_in'] = (_) =>
          throw const BackendException('Caps Lock is on at the PC');
      await signIn(tester);
      expect(
        find.text('The dongle refused: Caps Lock is on at the PC'),
        findsOne,
      );
      expect(find.text('Sign in'), findsOne);
      expect(platform.isSecret, true);
      expectNoTrace(tester);
    });
  });

  for (final (name, size, isPhone, scale) in [
    ('a small phone with large text', const Size(320, 600), true, 2.0),
    ('a computer', const Size(1280, 800), false, 1.0),
  ]) {
    testWidgets('all steps fit $name', (tester) async {
      await start(tester, size: size, isPhone: isPhone, textScale: scale);
      await tap(tester, 'Choose the system');
      await tap(tester, 'Other Linux');
      await tap(tester, 'IceWM');
      await tap(tester, 'Other Linux');
      await tap(tester, 'Not sure?');
      await tap(tester, 'Only text, and no mouse pointer');
      await tap(tester, 'Sign in on a console');
      await tap(tester, 'Open console 6');
      await tap(tester, 'login: yz/');
      await tester.enterText(find.byType(TextField).first, 'maria');
      await tester.enterText(find.byType(TextField).last, _password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Look at the PC again'), findsOne);
      if (isPhone) return;
      await tester.tap(find.byTooltip('Back').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Sign in on a console'), findsOne);
    });
  }

  testWidgets('the catalog works with the keyboard alone', (tester) async {
    await start(tester, size: const Size(1280, 800), isPhone: false);
    await tap(tester, 'Choose the system');
    await tester.pumpAndSettle();
    expect(tester.testTextInput.hasAnyClients, true);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(state.choice!.system.id, 'windows');
  });

  testWidgets('a line says its system and that it is chosen', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(tester, systems: ['debian']);
    await tap(tester, 'Debian');
    expect(
      tester.getSemantics(find.text('Debian').hitTestable().first),
      isSemantics(isButton: true, isSelected: true),
    );
    semantics.dispose();
  });
}
