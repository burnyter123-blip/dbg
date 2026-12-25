import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/app_state.dart';
import 'package:rdbg_app/assistant/plan.dart';
import 'package:rdbg_app/assistant/providers.dart';
import 'package:rdbg_app/assistant/conversation.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/link/device_link.dart';
import 'package:rdbg_app/main.dart';
import 'package:rdbg_app/settings.dart';
import 'package:rdbg_app/screen/remote_screen.dart';
import 'package:rdbg_app/ui/assistant_page.dart';
import 'package:rdbg_app/ui/navigation.dart';
import 'package:rdbg_app/ui/screen_surface.dart';
import 'package:rdbg_app/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:rdbg_app/platform/app_window.dart';

import 'support/fake_backend.dart';
import 'support/load_actions.dart';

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

/// A device that pairs without a code, or refuses.
class _Bluetooth extends NoBluetooth {
  LinkException? refusal;
  LinkException? problem;

  /// Whether a search continues after the first result.
  bool goesOn = false;

  @override
  Stream<List<FoundDevice>> scan() => switch (problem) {
    final problem? => Stream.error(problem),
    null => _find(),
  };

  Stream<List<FoundDevice>> _find() async* {
    yield const [FoundDevice(id: '1', name: 'rdbg-1234', signal: -60)];
    if (goesOn) await Completer<void>().future;
  }

  @override
  Future<DeviceLink> connect(FoundDevice device) async {
    if (refusal case final refusal?) throw refusal;
    return _Link();
  }
}

const _status = {
  'os': 'windows',
  'layout': 'de',
  'agent_connected': true,
  'msc_image': 'agent',
  'firmware': '0.1.0',
  'sd_present': true,
};
const _agent = {
  'name': 'RECEPTION-PC',
  'os': 'windows',
  'os_version': 'Windows 11 Pro 24H2',
  'arch': 'x86_64',
  'user': 'Maria',
  'elevated': false,
  'shells': ['powershell', 'cmd'],
  'agent_version': '0.1.0',
  'session': 'one',
};

/// The largest setting: twice the size for text, and less for what is large.
class _AndroidTextScaler extends TextScaler {
  const _AndroidTextScaler();

  @override
  double scale(double fontSize) => fontSize < 20 ? fontSize * 2 : fontSize + 20;

  @override
  double get textScaleFactor => 2;
}

const _phone = Size(360, 700);
const _desktop = Size(1280, 800);

void main() {
  late FakeBackend backend;
  late _Bluetooth bluetooth;
  late AppState state;
  late FakePlatform platform;

  Future<void> start(
    WidgetTester tester,
    Size size, {
    bool isPhone = false,
    AppWindow? window,
    List<String> systems = const ['windows'],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'systems': systems});
    backend = FakeBackend({
      'list_directory': (_) => [
        {'name': 'notes.txt', 'directory': false, 'size': 2048, 'modified': 0},
        {'name': 'Documents', 'directory': true, 'size': 0, 'modified': 0},
      ],
      'call_tool': (params) => 'done',
      'new_token': (_) => 't' * 43,
      ...screenAnswers(),
    });
    bluetooth = _Bluetooth();
    platform = FakePlatform(isPhone: isPhone, bluetooth: bluetooth)
      ..window = window;
    state = AppState(
      backend: backend,
      settings: await Settings.load(MemorySecretStore()),
      platform: platform,
      claudeEndpoint: Uri.parse('http://127.0.0.1:9/'),
    );
    await tester.pumpWidget(RdbgApp(state: state));
  }

  /// Scroll to what the bars at the top and bottom would otherwise cover.
  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pump();
  }

  Future<void> pair(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tap(find.text('rdbg-1234'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> connect(WidgetTester tester, {bool withAgent = true}) async {
    await pair(tester);
    // The page waits for the first status with an indicator that moves.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    backend.emit({
      'event': 'device',
      'status': {..._status, 'agent_connected': withAgent},
    });
    if (withAgent) backend.emit({'event': 'agent', 'agent': _agent});
    await tester.pumpAndSettle();
  }

  /// Opens a page the way an operator does: from the list at the side, from the
  /// title of the current page, or from the first page.
  Future<void> open(
    WidgetTester tester,
    AppPage page, {
    bool settles = true,
  }) async {
    Future<void> settle() => settles
        ? tester.pumpAndSettle()
        : tester.pump().then((_) => tester.pump(const Duration(seconds: 1)));
    final titles = find.byTooltip('Go to another page').hitTestable();
    final panel = find.byTooltip('Open the assistant').hitTestable();
    final Finder target;
    final isMissing =
        titles.evaluate().isEmpty &&
        panel.evaluate().isEmpty &&
        find.text(page.titleIn(state)).evaluate().isEmpty &&
        find.byTooltip(page.title).evaluate().isEmpty &&
        !(page == AppPage.assistant &&
            find.byTooltip('Ask the assistant').evaluate().isNotEmpty);
    if (isMissing) {
      // Every other page leads there.
      await open(tester, AppPage.settings, settles: settles);
      return open(tester, page, settles: settles);
    }
    if (page == AppPage.assistant && panel.evaluate().isNotEmpty) {
      target = panel;
    } else if (titles.evaluate().isNotEmpty) {
      await tester.tap(titles);
      await settle();
      target = find.text(page.titleIn(state)).last;
    } else if (find.byTooltip(page.title).hitTestable().evaluate().isNotEmpty) {
      target = find.byTooltip(page.title).hitTestable();
    } else if (page == AppPage.assistant &&
        find.byTooltip('Ask the assistant').evaluate().isNotEmpty) {
      target = find.byTooltip('Ask the assistant');
    } else {
      target = find.text(page.titleIn(state)).first;
    }
    await Scrollable.maybeOf(
      tester.element(target),
    )?.position.ensureVisible(tester.renderObject(target), alignment: 0.5);
    await tester.pump();
    await tester.tap(target);
    await settle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  void run({String source = 'mcp', int id = 1}) => backend.emit({
    'event': 'activity',
    'id': id,
    'state': 'running',
    'source': source,
    'tool': 'run_command',
    'arguments': {'command': 'dir'},
  });

  const pages = [
    AppPage.actions,
    AppPage.terminal,
    AppPage.files,
    AppPage.screen,
    AppPage.input,
    AppPage.assistant,
    AppPage.activity,
    AppPage.device,
    AppPage.settings,
  ];

  for (final (name, size) in [('phone', _phone), ('desktop', _desktop)]) {
    testWidgets('every page fits at $name width', (tester) async {
      await start(tester, size);
      await connect(tester);
      expect(state.phase, LinkPhase.connected);
      expect(find.textContaining('Connected as'), findsOne);
      for (final page in pages) {
        await open(tester, page);
      }
    });
  }

  testWidgets('a reset of the agent link is not shown as a loss', (
    tester,
  ) async {
    await start(tester, _desktop);
    await connect(tester);
    backend
      ..emit({'event': 'agent', 'agent': null, 'reason': 'reset'})
      ..emit({
        'event': 'device',
        'status': {..._status, 'agent_connected': false},
      });
    await tester.pump();
    expect(find.text('Connecting to agent'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('No agent'), findsOneWidget);
  });

  group('actions', () {
    const source = '''
name: Greet
inputs:
  - {id: who, label: Who}
  - {id: loud, label: Loud, type: checkbox}
steps:
  - {name: Say it, run: echo}
  - name: Choose
    ask:
      - {id: ways, label: Ways, type: multiselect, options: [One, Two, Three]}
  - {name: End, pause: "{{who}} has heard it."}
''';

    Future<void> press(WidgetTester tester, String text) async {
      await reveal(tester, find.text(text).last);
      await tester.tap(find.text(text).last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    for (final (name, size) in [('phone', _phone), ('desktop', _desktop)]) {
      testWidgets('ask, run and wait at $name width', (tester) async {
        await start(tester, size);
        await connect(tester);
        await loadActions(tester, state);
        state.actions.save(source);
        await open(tester, AppPage.actions);
        await press(tester, 'Greet');
        await press(tester, 'Run');
        expect(state.run, null);
        expect(find.text('Fill this in.'), findsOne);
        await tester.enterText(find.byType(TextField).last, 'Maria');
        await press(tester, 'Loud');
        backend.answers['call_tool'] = (_) => 'Exit code: 5\nno voice\n';
        await press(tester, 'Run');
        expect(find.text('A step has failed'), findsOne);
        expect(find.textContaining('no voice'), findsOne);
        backend.answers['call_tool'] = (_) => 'Exit code: 0\nhello\n';
        await press(tester, 'Try again');
        expect(
          (backend.sent('call_tool').last['arguments']! as Map)['command'],
          contains("\$who = 'Maria'\n\$loud = \$true"),
        );
        expect(find.text('hello'), findsOne);
        // Faster than the next frame.
        await reveal(tester, find.text('Two'));
        await tester.tap(find.text('One'));
        await tester.tap(find.text('Three'));
        await press(tester, 'Continue');
        expect(state.run!.values['ways'], ['One', 'Three']);
        expect(find.text('Maria has heard it.'), findsOne);
        await open(tester, AppPage.files);
        await open(tester, AppPage.actions);
        expect(find.text('waits for you'), findsOne);
        await press(tester, 'waits for you');
        await press(tester, 'Continue');
        expect(find.text('Done'), findsOne);
        await press(tester, 'Close');
        expect(find.text('Included'), findsOne);
      });
    }

    testWidgets('say what is missing', (tester) async {
      await start(tester, _desktop);
      await connect(tester, withAgent: false);
      await loadActions(tester, state);
      await open(tester, AppPage.actions);
      await press(tester, 'Fix printing');
      expect(find.textContaining('needs the rdbg agent'), findsOne);
      final run = find.widgetWithText(FilledButton, 'Run');
      expect(tester.widget<FilledButton>(run).onPressed, null);
      backend.emit({
        'event': 'device',
        'status': {..._status},
      });
      backend.emit({'event': 'agent', 'agent': _agent});
      await tester.pumpAndSettle();
      expect(find.textContaining('needs administrator rights'), findsOne);
      expect(tester.widget<FilledButton>(run).onPressed, null);
    });

    testWidgets('can be written, changed and deleted', (tester) async {
      await start(tester, _phone);
      await connect(tester);
      await loadActions(tester, state);
      await open(tester, AppPage.actions);
      await tester.tap(find.byTooltip('Add an action'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Write or paste one'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'name: x');
      await press(tester, 'Save');
      expect(state.actions.own, isEmpty);
      expect(find.byType(TextField), findsOne);
      await tester.enterText(
        find.byType(TextField),
        'REM Title: Look\nGUI r\nSTRING powershell -w hidden\nENTER',
      );
      await press(tester, 'Save');
      expect(state.actions.own.single.name, 'Look');
      expect(find.textContaining('Look at the steps before'), findsOne);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(state.actions.own, isEmpty);
      expect(find.text('Included'), findsOne);
    });

    testWidgets('a link can be entered', (tester) async {
      await start(tester, _phone);
      await connect(tester);
      await loadActions(tester, state);
      await open(tester, AppPage.actions);
      await tester.tap(find.byTooltip('Add an action'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a link'));
      await tester.pumpAndSettle();
      expect(find.text('Add from a link'), findsOne);
    });
  });

  testWidgets('the agent is started for the chosen system and keyboard', (
    tester,
  ) async {
    await start(tester, _phone);
    await connect(tester, withAgent: false);
    backend.answers['call_tool'] = (_) =>
        throw const BackendException('Caps Lock is on at the PC');
    expect(find.text('Start'), findsOne);
    expect(find.textContaining('types garbage'), findsOne);
    expect(find.textContaining('the person at the PC confirms'), findsOne);
    final asAdministrator = find.widgetWithText(
      FilledButton,
      'Start as administrator',
    );
    expect(find.widgetWithText(OutlinedButton, 'Start'), findsOne);
    expect(
      tester.getTopLeft(asAdministrator).dy,
      lessThan(tester.getTopLeft(find.text('Start')).dy),
    );
    await reveal(tester, asAdministrator);
    await tester.tap(asAdministrator);
    await tester.pumpAndSettle();
    expect(backend.sent('call_tool').last['arguments'], {
      'system': 'windows',
      'admin': true,
    });
    await reveal(tester, find.text('Start'));
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(backend.sent('call_tool').last['arguments'], {
      'system': 'windows',
      'admin': false,
    });
    expect(
      find.text('The dongle refused: Caps Lock is on at the PC'),
      findsOneWidget,
    );
    Semantics choice(String name) => tester.widget<Semantics>(
      find
          .ancestor(
            of: find.text(name),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.selected != null,
            ),
          )
          .first,
    );
    expect(choice('German').properties.selected, true);
    await reveal(tester, find.text('US'));
    await tester.tap(find.text('US'));
    expect(backend.requests.last.$2, {
      'source': 'operator',
      'name': 'set_layout',
      'arguments': {'layout': 'us'},
    });
    await tester.pump();
    backend.emit({
      'event': 'device',
      'status': {..._status, 'agent_connected': false, 'layout': 'us'},
    });
    await tester.pumpAndSettle();
    expect(choice('US').properties.selected, true);
    expect(choice('German').properties.selected, false);
  });

  testWidgets('without the simulator the app does not mention it', (
    tester,
  ) async {
    await start(tester, _desktop);
    expect(find.textContaining('imulated'), findsNothing);
  });

  testWidgets('a refused pairing says how to allow it', (tester) async {
    await start(tester, _phone);
    bluetooth.refusal = const LinkException(pairingRefused);
    await pair(tester);
    await tester.pumpAndSettle();
    expect(find.text(pairingRefused), findsOneWidget);
  });

  testWidgets('deleting asks first', (tester) async {
    await start(tester, _phone);
    await connect(tester);
    await open(tester, AppPage.files);
    await tester.tap(find.byTooltip('Actions for notes.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text(r'Deletes ~\notes.txt from the PC.'), findsOneWidget);
    expect(backend.requests.where((r) => r.$1 == 'call_tool'), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(backend.requests.lastWhere((r) => r.$1 == 'call_tool').$2, {
      'source': 'operator',
      'name': 'file_delete',
      'arguments': {'path': r'~\notes.txt', 'recursive': false},
    });
  });

  testWidgets('captured keys go to the client until right Ctrl', (
    tester,
  ) async {
    await start(tester, _desktop);
    await connect(tester);
    await open(tester, AppPage.input);
    await tester.ensureVisible(find.text('Send my keys'));
    await tester.tap(find.text('Send my keys'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.sendKeyEvent(LogicalKeyboardKey.controlRight);
    await tester.pump();
    expect(find.text('Send my keys'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    await tester.pump();
    expect(
      [
        for (final (method, params) in backend.requests)
          if (method == 'live_input') params,
      ],
      [
        {
          'keys': ['enter'],
        },
        {
          'keys': ['f5'],
        },
      ],
    );
  });

  testWidgets('the pad moves, clicks and drags', (tester) async {
    await start(tester, _phone);
    await connect(tester);
    await open(tester, AppPage.input);
    final pad = find.text('Touchpad');
    await tester.tap(pad);
    await tester.drag(pad, const Offset(0, 40));
    await tester.pumpAndSettle();
    final mouse = [
      for (final (method, params) in backend.requests)
        if (method == 'live_input') params['mouse'] as Map,
    ];
    expect(mouse[0]['buttons'], 1);
    expect(mouse[1]['buttons'], 0);
    expect(mouse.skip(2).fold(0, (sum, m) => sum + (m['dy'] as int)), 60);
  });

  testWidgets('running calls can be stopped from every page', (tester) async {
    await start(tester, _phone);
    await connect(tester);
    run();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (final page in [AppPage.first, ...pages]) {
      if (page != AppPage.first) await open(tester, page, settles: false);
      expect(find.text('Running dir').hitTestable(), findsOne, reason: '$page');
      backend.requests.clear();
      await tester.tap(find.text('Stop').hitTestable());
      expect(backend.sent('stop_all'), hasLength(1), reason: '$page');
    }
  });

  testWidgets('Enter sends the whole message', (tester) async {
    await start(tester, _desktop);
    await state.settings.setKey(Provider.claude, 'test-key');
    await open(tester, AppPage.assistant);
    final field = find.descendant(
      of: find.byType(AssistantPage),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'Check the disk');
    await tester.enterText(field, 'Check the disk\n');
    await tester.pump();
    final items = state.conversation.items;
    expect((items.first as OperatorMessage).text, 'Check the disk');
    state.conversation.stop();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the MCP command hides the token until asked', (tester) async {
    await start(tester, _desktop);
    await open(tester, AppPage.settings);
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('claude mcp add --transport http'), findsOne);
    expect(find.textContaining('t' * 43), findsNothing);
    await tester.ensureVisible(find.text('Show token'));
    await tester.tap(find.text('Show token'));
    await tester.pumpAndSettle();
    expect(find.textContaining('t' * 43), findsOne);
  });

  group('the screen page', () {
    final surface = find.byType(ScreenSurface);

    Future<void> show(
      WidgetTester tester,
      Size size, {
      bool isPhone = false,
    }) async {
      await start(tester, size, isPhone: isPhone);
      await connect(tester);
      await open(tester, AppPage.screen);
      state.screen.decode = fakeDecode;
      await tester.tap(find.text('Show the screen'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(state.screen.phase, ScreenPhase.running);
      backend.show(emptyPicture(4));
      await tester.pumpAndSettle();
    }

    List<(int, int)> pointer() => [
      for (final report in backend.sent('screen_pointer'))
        (report['buttons'] as int, report['wheel'] as int),
    ];

    testWidgets('needs the agent', (tester) async {
      await start(tester, _phone);
      await connect(tester);
      backend
        ..emit({'event': 'agent', 'agent': null, 'reason': 'gone'})
        ..emit({
          'event': 'device',
          'status': {..._status, 'agent_connected': false},
        });
      await tester.pump(const Duration(seconds: 5));
      await open(tester, AppPage.screen);
      expect(
        find.textContaining('Keyboard and mouse work without it'),
        findsOne,
      );
    });

    testWidgets('passes the mouse and the keys on', (tester) async {
      await show(tester, _desktop);
      final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      final center = tester.getCenter(surface);
      await mouse.addPointer(location: center);
      await mouse.moveTo(center);
      await mouse.down(center);
      await mouse.up();
      await tester.sendEventToBinding(
        PointerScrollEvent(position: center, scrollDelta: const Offset(0, 100)),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(pointer(), [(0, 0), (2, 0), (0, 0), (0, -2)]);
      expect(backend.sent('screen_pointer').first['x'], 960);
      expect(backend.sent('screen_pointer').first['y'], 540);
      expect(backend.sent('live_input'), [
        {
          'keys': ['enter'],
        },
      ]);
      await tester.sendKeyEvent(LogicalKeyboardKey.controlRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      expect(backend.sent('live_input'), hasLength(1));
      await tester.pump();
      await tester.pump(RemoteScreen.settleTime);
    });

    testWidgets('ignores buttons next to the picture', (tester) async {
      await show(tester, _phone);
      final mouse = await tester.startGesture(
        tester.getTopLeft(surface) + const Offset(50, 2),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveTo(tester.getCenter(surface));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(pointer().every((r) => r.$1 == 0), true);
      await tester.pump(RemoteScreen.settleTime);
    });

    testWidgets('fingers click, drag, scroll and enlarge', (tester) async {
      await show(tester, _phone, isPhone: true);
      final center = tester.getCenter(surface);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(center + const Offset(6, 0));
      await tester.pumpAndSettle();
      expect(pointer(), [(1, 0), (0, 0), (1, 0), (0, 0)]);
      expect({for (final r in backend.sent('screen_pointer')) r['x']}, {960});

      backend.requests.clear();
      await tester.longPressAt(center);
      await tester.pumpAndSettle();
      expect(pointer(), [(2, 0), (0, 0)]);

      backend.requests.clear();
      await tester.dragFrom(center, const Offset(50, 0));
      await tester.pumpAndSettle();
      expect(pointer().first, (1, 0));
      expect(pointer().last, (0, 0));
      expect(pointer().where((r) => r.$1 == 0), hasLength(1));

      backend.requests.clear();
      final first = await tester.startGesture(center - const Offset(40, 0));
      final second = await tester.startGesture(center + const Offset(40, 0));
      for (var step = 0; step < 6; step++) {
        await first.moveBy(const Offset(0, 10));
        await second.moveBy(const Offset(0, 10));
      }
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(pointer(), isNotEmpty);
      expect(pointer().every((r) => r.$1 == 0 && r.$2 > 0), true);
      expect(state.screen.view!.isZoomed, false);

      backend.requests.clear();
      final left = await tester.startGesture(center - const Offset(40, 0));
      final right = await tester.startGesture(center + const Offset(40, 0));
      for (var step = 0; step < 4; step++) {
        await left.moveBy(const Offset(-20, 0));
        await right.moveBy(const Offset(20, 0));
      }
      await left.up();
      await right.up();
      expect(pointer(), isEmpty);
      expect(state.screen.view!.isZoomed, true);
      await tester.pump(RemoteScreen.settleTime);
      expect(backend.sent('screen_start').single['area'], isNotNull);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Whole screen'));
      await tester.pump(RemoteScreen.settleTime);
      expect(backend.sent('screen_start').last['area'], isNull);
    });

    testWidgets('a cancelled or interrupted drag lets go', (tester) async {
      await show(tester, _phone, isPhone: true);
      final center = tester.getCenter(surface);
      final finger = await tester.startGesture(center);
      await finger.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(pointer().last, (1, 0));
      await finger.cancel();
      await tester.pump();
      expect(pointer().last, (0, 0));

      final drag = await tester.startGesture(center);
      await drag.moveBy(const Offset(40, 0));
      final other = await tester.startGesture(center + const Offset(80, 0));
      await tester.pump();
      expect(pointer().last, (0, 0));
      await drag.up();
      await other.up();
      await tester.pumpAndSettle();
      expect(pointer().last, (0, 0));
    });

    testWidgets('stops when it is left and goes on afterwards', (tester) async {
      await show(tester, _phone, isPhone: true);
      final finger = await tester.startGesture(tester.getCenter(surface));
      await finger.moveBy(const Offset(40, 0));
      await tester.pump();
      await open(tester, AppPage.files);
      expect(pointer().last, (0, 0));
      expect(backend.sent('screen_stop'), hasLength(1));
      await finger.up();
      await open(tester, AppPage.screen, settles: false);
      expect(state.screen.phase, ScreenPhase.running);
      backend.show(emptyPicture(4));

      void lifecycle(List<AppLifecycleState> states) =>
          states.forEach(tester.binding.handleAppLifecycleStateChanged);
      const away = [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ];
      const back = [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ];
      lifecycle(away);
      expect(state.screen.phase, ScreenPhase.off);
      lifecycle(back);
      await tester.pump();
      backend.show(emptyPicture(4));
      await tester.pumpAndSettle();
      expect(state.screen.phase, ScreenPhase.running);

      await open(tester, AppPage.files);
      lifecycle([...away, ...back]);
      await tester.pumpAndSettle();
      expect(state.screen.phase, ScreenPhase.off);

      await open(tester, AppPage.screen, settles: false);
      await tester.tap(find.byTooltip('Stop watching'));
      await tester.pumpAndSettle();
      await open(tester, AppPage.files);
      await open(tester, AppPage.screen);
      expect(find.text('Show the screen'), findsOne);
    });

    testWidgets('full screen ends with back and with the connection', (
      tester,
    ) async {
      await show(tester, _phone, isPhone: true);
      await tester.tap(find.byTooltip('Full screen'));
      tester.view.physicalSize = const Size(700, 360);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back'), findsNothing);
      expect(find.text('RECEPTION-PC').hitTestable(), findsNothing);
      expect(find.text('Not administrator'), findsOne);
      await tester.tap(find.byTooltip('Keyboard'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await tester.pumpAndSettle();
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back').hitTestable(), findsOne);
      expect(state.screen.phase, ScreenPhase.running);

      await tester.tap(find.byTooltip('Full screen'));
      await tester.pumpAndSettle();
      await state.disconnect();
      await tester.pumpAndSettle();
      expect(find.text('No device'), findsOne);
      expect(state.screen.phase, ScreenPhase.off);
    });

    testWidgets('says when the PC hides its screen', (tester) async {
      await show(tester, _phone, isPhone: true);
      backend.emit({
        'event': 'screen',
        'pointer': null,
        'bytes_per_second': 2048,
        'frames_per_second': 1.5,
        'hidden': true,
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('has to answer it'), findsOne);
      expect(find.text('1.5 fps'), findsOne);
      await tester.tapAt(tester.getTopLeft(surface) + const Offset(180, 200));
      await tester.pumpAndSettle();
      expect(pointer(), isEmpty);
    });

    testWidgets('shows the whole notice with large text', (tester) async {
      await show(tester, const Size(320, 640), isPhone: true);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      backend.emit({
        'event': 'screen',
        'pointer': null,
        'bytes_per_second': 0,
        'frames_per_second': 0,
        'hidden': true,
      });
      await tester.pumpAndSettle();
      final notice = tester.getRect(find.textContaining('has to answer it'));
      final picture = tester.getRect(surface);
      expect(picture.contains(notice.topLeft), true);
      expect(picture.contains(notice.bottomRight), true);
      await tester.pump(RemoteScreen.settleTime);
    });

    testWidgets('fits small phones with large text and a keyboard', (
      tester,
    ) async {
      await show(tester, const Size(320, 600), isPhone: true);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(
            tester.view,
          ).copyWith(textScaler: const _AndroidTextScaler()),
          child: RdbgApp(state: state),
        ),
      );
      await open(tester, AppPage.screen);
      await tester.tap(find.byTooltip('Keyboard'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(640, 340);
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await tester.pumpAndSettle();
      expect(state.screen.phase, ScreenPhase.running);
      await tester.pump(RemoteScreen.settleTime);
    });
  });

  testWidgets('Claude sees the screen only when that is switched on', (
    tester,
  ) async {
    await start(tester, _desktop);
    backend.tools.addAll([
      FakeBackend.simpleTool('screenshot'),
      FakeBackend.simpleTool('pointer'),
    ]);
    state.newConversation();
    expect(backend.sent('set_screen_access'), [
      {'allowed': false},
    ]);
    expect(state.conversation.hasTool('screenshot'), false);
    await open(tester, AppPage.settings);
    final access = find.textContaining('Let the assistant see the screen');
    await reveal(tester, access);
    await tester.tap(access);
    await tester.pumpAndSettle();
    expect(state.settings.screenAccess, true);
    expect(backend.sent('set_screen_access').last, {'allowed': true});
    expect(state.conversation.hasTool('screenshot'), true);
    expect(state.conversation.hasTool('pointer'), true);
    await tester.tap(access);
    await tester.pumpAndSettle();
    expect(backend.sent('set_screen_access').last, {'allowed': false});
    expect(state.conversation.hasTool('pointer'), false);
  });

  testWidgets('a picture in the chat can be enlarged', (tester) async {
    await start(tester, _phone, isPhone: true);
    await state.settings.setKey(Provider.claude, 'test-key');
    state.conversation.items.add(
      ToolUse('screenshot', const {})
        ..state = ToolState.done
        ..pictures = [ToolPicture('image/png', onePixel)],
    );
    await open(tester, AppPage.assistant);
    await tester.tap(find.byTooltip('Enlarge the picture'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
  });

  testWidgets('the rights of the agent can be read on every page', (
    tester,
  ) async {
    await start(tester, _phone, isPhone: true);
    await connect(tester);
    backend.emit({
      'event': 'agent',
      'agent': {..._agent, 'elevated': true},
    });
    backend.emit({
      'event': 'activity',
      'id': 1,
      'state': 'running',
      'source': 'mcp',
      'tool': 'run_command',
      'arguments': {'command': 'dir'},
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (final page in [AppPage.first, ...pages]) {
      if (page != AppPage.first) await open(tester, page, settles: false);
      final rights = find.text('Administrator').hitTestable();
      expect(rights, findsOne, reason: '$page');
      expect(tester.widget<Text>(rights).overflow, isNull);
      expect(find.text('Stop').hitTestable(), findsOne, reason: '$page');
    }
  });

  testWidgets('the first page follows the connection', (tester) async {
    await start(tester, _phone, isPhone: true);
    expect(find.text('Connect a device'), findsOne);
    await connect(tester, withAgent: false);
    expect(find.text('Start the agent'), findsOne);
    for (final page in [
      AppPage.input,
      AppPage.assistant,
      AppPage.device,
      AppPage.activity,
      AppPage.settings,
    ]) {
      await open(tester, page);
      expect(find.byTooltip('Back').hitTestable(), findsOne, reason: '$page');
      await tester.tap(find.byTooltip('Back').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byTooltip('Disconnect').hitTestable(), findsOne);
    }
    backend
      ..emit({'event': 'device', 'status': _status})
      ..emit({'event': 'agent', 'agent': _agent});
    await tester.pumpAndSettle();
    expect(find.textContaining('Connected as'), findsOne);
    await state.disconnect();
    await tester.pumpAndSettle();
    expect(find.text('Connect a device'), findsOne);
  });

  testWidgets('leaving "Start the agent" asks before it disconnects', (
    tester,
  ) async {
    await start(tester, _phone, isPhone: true);
    await connect(tester, withAgent: false);
    await back(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(state.phase, LinkPhase.connected);
    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Disconnect'));
    await tester.pumpAndSettle();
    expect(state.phase, LinkPhase.disconnected);
  });

  testWidgets('rescue mode shows the way into the boot menu', (tester) async {
    await start(tester, _phone, isPhone: true);
    await connect(tester);
    void setImage(String image) => backend
      ..emit({'event': 'agent', 'agent': null})
      ..emit({
        'event': 'device',
        'status': {..._status, 'agent_connected': false, 'msc_image': image},
      });
    Map<String, Object?> lastCall() => backend.sent('call_tool').last;
    setImage('agent');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Rescue mode'));
    await tester.tap(find.text('Rescue mode'));
    await tester.pumpAndSettle();
    expect(backend.sent('call_tool'), isEmpty);
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(lastCall(), containsPair('name', 'set_msc_image'));
    expect(lastCall()['arguments'], {'image': 'rescue'});
    setImage('rescue');
    await tester.pumpAndSettle();
    expect(find.text('Start as administrator'), findsNothing);
    expect(
      find.text('Restart the PC, or switch it on.').hitTestable(),
      findsOne,
    );
    await reveal(tester, find.text('F12'));
    await tester.tap(find.text('F12'));
    await tester.pumpAndSettle();
    expect(lastCall()['arguments'], {
      'keys': ['f12'],
    });
    await reveal(tester, find.text('End rescue mode'));
    await tester.tap(find.text('End rescue mode'));
    await tester.pumpAndSettle();
    expect(lastCall()['arguments'], {'image': 'agent'});
  });

  for (final (name, size) in [('narrow', _phone), ('wide', _desktop)]) {
    testWidgets('the app is its own title bar when $name', (tester) async {
      final window = FakeWindow();
      await start(tester, size, window: window);
      await tester.pumpAndSettle();
      Finder button(String label) => find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == label,
      );
      await tester.tap(button('Minimize'));
      await tester.tap(button('Maximize'));
      expect(window.calls, ['minimize', 'toggleMaximized']);
      window.calls.clear();
      window.shape.value = WindowShape.maximized;
      await tester.pump();
      expect(button('Maximize'), findsNothing);
      await tester.tap(button('Restore'));
      await tester.tap(button('Close'));
      expect(window.calls, ['toggleMaximized', 'close']);
      window.calls.clear();

      final empty = Offset(size.width / 2, 20);
      await tester.dragFrom(empty, const Offset(80, 40));
      expect(window.calls, ['move']);
      window.calls.clear();
      await tester.tapAt(empty);
      await tester.tapAt(empty);
      await tester.tapAt(empty);
      expect(window.calls, ['toggleMaximized']);
      window.calls.clear();
      await tester.dragFrom(
        Offset(size.width / 2, size.height / 2),
        const Offset(80, 40),
      );
      expect(window.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('buttons in the bar work next to those of the window', (
    tester,
  ) async {
    final window = FakeWindow();
    await start(tester, _desktop, window: window);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open the assistant'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close the assistant'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Open the assistant').hitTestable(), findsOne);
    expect(window.calls, isEmpty);
  });

  testWidgets('another agent leads to the page of the PC', (tester) async {
    await start(tester, _phone, isPhone: true);
    await connect(tester);
    await open(tester, AppPage.device);
    await reveal(tester, find.text('Start the agent again'));
    await tester.tap(find.text('Start the agent again'));
    await tester.pumpAndSettle();
    expect(find.text('Start as administrator').hitTestable(), findsOne);
    backend.emit({
      'event': 'agent',
      'agent': {..._agent, 'session': 'two'},
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Connected as').hitTestable(), findsOne);
  });

  testWidgets('the title leads to every page and back home', (tester) async {
    await start(tester, _phone, isPhone: true);
    await connect(tester);
    await open(tester, AppPage.files);
    await tester.tap(find.byTooltip('Go to another page').hitTestable());
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    for (final page in [AppPage.first, ...pages]) {
      expect(
        find.descendant(of: sheet, matching: find.text(page.titleIn(state))),
        findsOne,
        reason: '$page',
      );
    }
    await tester.tap(
      find.descendant(of: sheet, matching: find.text('Terminal')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Open PowerShell').hitTestable(), findsOne);
    await back(tester);
    expect(find.textContaining('Connected as').hitTestable(), findsOne);
  });

  testWidgets('pages keep their state', (tester) async {
    await start(tester, _phone, isPhone: true);
    await connect(tester);
    await state.settings.setKey(Provider.claude, 'test-key');
    backend.answers['session_open'] = (_) => 7;
    var reads = 0;
    backend.answers['session_read'] = (_) => reads++ == 0
        ? {'text': 'PS C:\\> ', 'ended': false}
        : Completer<Object?>().future;
    await open(tester, AppPage.terminal);
    await tester.tap(find.text('Open PowerShell'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).hitTestable(), 'ipconfig');
    await open(tester, AppPage.files);
    await tester.tap(find.text('Documents'));
    await tester.pumpAndSettle();
    await open(tester, AppPage.assistant);
    await tester.enterText(find.byType(TextField).hitTestable(), 'Look at');

    await open(tester, AppPage.terminal);
    expect(find.textContaining('PS C:', findRichText: true), findsOne);
    expect(find.text('ipconfig').hitTestable(), findsOne);
    expect(backend.sent('session_open'), hasLength(1));
    expect(backend.sent('session_close'), isEmpty);
    await open(tester, AppPage.files);
    expect(find.text('Home').hitTestable(), findsOne);
    expect(backend.sent('list_directory'), hasLength(2));
    await open(tester, AppPage.assistant);
    expect(find.text('Look at').hitTestable(), findsOne);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a question on the first page opens the chat with it', (
    tester,
  ) async {
    await start(tester, _phone, isPhone: true);
    await connect(tester);
    await tester.enterText(find.byType(TextField), 'Check the disk');
    await tester.tap(find.byTooltip('Ask the assistant'));
    await tester.pumpAndSettle();
    // Without a provider it waits until it can be sent.
    expect(find.text('Set up the assistant'), findsOne);
    expect(state.conversation.items, isEmpty);
    await state.settings.setKey(Provider.claude, 'test-key');
    await tester.pumpAndSettle();
    expect(find.text('Check the disk').hitTestable(), findsOne);

    await back(tester);
    await tester.enterText(find.byType(TextField).hitTestable(), 'And memory');
    await tester.tap(find.byTooltip('Ask the assistant').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      (state.conversation.items.first as OperatorMessage).text,
      'And memory',
    );
    expect(find.text('And memory').hitTestable(), findsOne);
    state.conversation.stop();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Claude can stay open next to every page', (tester) async {
    await start(tester, _desktop);
    await connect(tester);
    await state.settings.setKey(Provider.claude, 'test-key');
    await tester.pumpAndSettle();
    expect(find.byType(AssistantPage), findsNothing);
    await tester.tap(find.byTooltip('Open the assistant'));
    await tester.pumpAndSettle();
    final panel = find.byType(AssistantPage);
    final field = find.descendant(of: panel, matching: find.byType(TextField));
    await tester.enterText(field, 'Look at');
    for (final page in pages) {
      if (page == AppPage.assistant) continue;
      await open(tester, page);
      expect(panel.hitTestable(), findsOne, reason: '$page');
      expect(find.byTooltip('Open the assistant'), findsNothing);
    }
    await tester.tap(find.byTooltip('Close the assistant'));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);

    // Without the room it lies over the page, which keeps its size.
    tester.view.physicalSize = const Size(900, 700);
    await tester.pumpAndSettle();
    final close = find.text('Add a provider');
    final before = tester.getRect(close);
    await tester.tap(find.byTooltip('Open the assistant'));
    await tester.pumpAndSettle();
    expect(find.text('Look at').hitTestable(), findsOne);
    expect(tester.getRect(close), before);

    // A narrow window shows it as a page, from which back leads on.
    tester.view.physicalSize = _phone;
    await tester.pumpAndSettle();
    expect(find.text('Look at').hitTestable(), findsNothing);
    await open(tester, AppPage.assistant);
    expect(find.text('Look at').hitTestable(), findsOne);
    tester.view.physicalSize = _desktop;
    await tester.pumpAndSettle();
    expect(find.text('Look at').hitTestable(), findsOne);
    expect(find.byTooltip('Close the assistant'), findsOne);
  });

  testWidgets('the wide layout always shows connection, code and Stop', (
    tester,
  ) async {
    await start(tester, _desktop);
    await connect(tester);
    backend.emit({
      'event': 'agent',
      'agent': {..._agent, 'elevated': true},
    });
    run();
    run(id: 2);
    await tester.pump();
    for (final page in pages) {
      await open(tester, page, settles: false);
      expect(find.text('Administrator').hitTestable(), findsWidgets);
      expect(find.text('Stop all (2)').hitTestable(), findsOne);
    }
    await tester.tap(find.text('Stop all (2)'));
    expect(backend.requests.last.$1, 'stop_all');
  });

  testWidgets('nothing moves when animations are switched off', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await start(tester, _phone, isPhone: true);
    bluetooth.goesOn = true;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search again'));
    await tester.pump();
    expect(find.text('Stop searching'), findsOne);
    // Only the feedback of the button takes a moment.
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, false);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, false);
  });

  testWidgets('bars blur only what is below them', (tester) async {
    await start(tester, _phone, isPhone: true);
    bool blurs() => tester
        .widget<BackdropFilter>(find.byType(BackdropFilter).first)
        .enabled;
    await tester.pumpAndSettle();
    expect(blurs(), false);
    await connect(tester, withAgent: false);
    expect(blurs(), false);
    await tester.drag(find.text('Start the agent'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(blurs(), true);
  });

  testWidgets('high contrast has solid bars', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.gnm.rdbg/display'),
      (_) async => true,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.gnm.rdbg/display'),
        null,
      ),
    );
    await start(tester, _phone, isPhone: true);
    await connect(tester);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('colours of text have enough contrast', (tester) async {
    double contrast(Color first, Color second) {
      final [dark, light] = [
        first.computeLuminance(),
        second.computeLuminance(),
      ]..sort();
      return (light + 0.05) / (dark + 0.05);
    }

    for (final brightness in Brightness.values) {
      final theme = buildTheme(brightness, touch: true);
      final palette = theme.extension<Palette>()!;
      for (final (text, surface) in [
        for (final surface in [
          palette.page,
          palette.card,
          palette.side,
          palette.fill,
        ]) ...[
          (palette.ink, surface),
          (palette.mute, surface),
          (palette.bad, surface),
        ],
        (palette.faint, palette.page),
        (palette.faint, palette.card),
        (palette.ink, palette.chosen),
        (palette.mute, palette.chosen),
        (palette.onMain, palette.main),
        (theme.colorScheme.onError, palette.bad),
        (palette.warn, palette.warnFill),
        (Palette.onPicture, Palette.picture),
      ]) {
        expect(
          contrast(text, surface),
          greaterThanOrEqualTo(4.5),
          reason: '$brightness: $text on $surface',
        );
      }
      for (final dot in [palette.good, palette.warn, palette.faint]) {
        for (final surface in [palette.page, palette.side, palette.chosen]) {
          expect(contrast(dot, surface), greaterThanOrEqualTo(3));
        }
      }
    }
  });

  group('on a phone', () {
    testWidgets('the back gesture can be cancelled or finished', (
      tester,
    ) async {
      Future<void> gesture(String method, [Object? arguments]) =>
          tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            SystemChannels.backGesture.name,
            SystemChannels.backGesture.codec.encodeMethodCall(
              MethodCall(method, arguments),
            ),
            (_) {},
          );
      Map<String, Object?> at(double progress) => {
        'touchOffset': [5.0 + progress * 100, 300.0],
        'progress': progress,
        'swipeEdge': 0,
      };
      await start(tester, _phone, isPhone: true);
      await open(tester, AppPage.settings);
      final title = find.text('Settings').hitTestable();
      final before = tester.getTopLeft(title);
      await gesture('startBackGesture', at(0));
      await gesture('updateBackGestureProgress', at(0.5));
      await tester.pump();
      expect(tester.getTopLeft(title), isNot(before));
      await gesture('cancelBackGesture');
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title), before);
      await gesture('startBackGesture', at(0));
      await gesture('commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('Connect a device').hitTestable(), findsOne);
    });

    testWidgets('a text field stays above the on-screen keyboard', (
      tester,
    ) async {
      await start(tester, _phone, isPhone: true);
      await connect(tester);
      await open(tester, AppPage.input);
      final field = find.byType(TextField).hitTestable();
      await tester.tap(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(field).dy, lessThan(_phone.height - 300));
    });

    testWidgets('everything to tap is large enough and has a name', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(tester, _phone, isPhone: true);
      await connect(tester);
      for (final page in pages) {
        await open(tester, page);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }
      semantics.dispose();
    });

    testWidgets('pages fit in landscape and with the keyboard open', (
      tester,
    ) async {
      await start(tester, _phone, isPhone: true);
      await connect(tester);
      for (final size in [
        const Size(920, 411),
        const Size(800, 360),
        const Size(640, 340),
        _phone,
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.byTooltip('Open the assistant'), findsNothing);
        for (final page in pages) {
          await open(tester, page);
          tester.view.viewInsets = const FakeViewPadding(bottom: 200);
          await tester.pumpAndSettle();
          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pumpAndSettle();
        }
      }
    });

    testWidgets('files fit with large text', (tester) async {
      await start(tester, _phone, isPhone: true);
      await connect(tester);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(
            tester.view,
          ).copyWith(textScaler: const _AndroidTextScaler()),
          child: RdbgApp(state: state),
        ),
      );
      await open(tester, AppPage.files);
      expect(find.text('notes.txt'), findsOne);
    });

    testWidgets('rotation keeps what is on the page', (tester) async {
      await start(tester, _phone, isPhone: true);
      await connect(tester);
      await open(tester, AppPage.terminal);
      await tester.tap(find.text('Run single commands'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).hitTestable(), 'ipconfig');
      tester.view.physicalSize = const Size(800, 360);
      await tester.pumpAndSettle();
      expect(find.text('ipconfig'), findsOne);
    });

    testWidgets('back leads to the first page, then out', (tester) async {
      final left = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          left.add(call.method);
          return null;
        },
      );
      await start(tester, _phone, isPhone: true);
      await open(tester, AppPage.settings);
      await back(tester);
      expect(find.text('Connect a device').hitTestable(), findsOne);
      expect(left, isNot(contains('SystemNavigator.pop')));
      await back(tester);
      expect(left, contains('SystemNavigator.pop'));
    });

    testWidgets('a connection is visible and ends from the notification', (
      tester,
    ) async {
      await start(tester, _phone, isPhone: true);
      platform.connectionNote = 'Notifications are off.';
      await connect(tester);
      expect(platform.connections, ['rdbg-1234']);
      expect(find.text('Notifications are off.'), findsOne);
      platform.disconnects.add(null);
      await tester.pumpAndSettle();
      expect(state.phase, LinkPhase.disconnected);
      expect(platform.connections.last, isNull);
    });

    testWidgets('a denied permission can be granted in the settings', (
      tester,
    ) async {
      await start(tester, _phone, isPhone: true);
      await tester.pumpAndSettle();
      bluetooth.problem = const PermissionException('Not allowed.');
      await tester.tap(find.text('Search again'));
      await tester.pumpAndSettle();
      expect(find.text('Not allowed.'), findsOne);
      await tester.tap(find.textContaining('app settings'));
      expect(platform.settingsOpened, 1);
    });

    testWidgets('there is no MCP server', (tester) async {
      await start(tester, _phone, isPhone: true);
      await open(tester, AppPage.settings);
      expect(find.textContaining('MCP'), findsNothing);
    });

    testWidgets('every page fits a small phone with twice the text size', (
      tester,
    ) async {
      // The letters of tests are far wider than real ones.
      await tester.runAsync(() async {
        for (final (family, file) in [
          ('Geist', 'Geist'),
          ('Geist Mono', 'GeistMono'),
        ]) {
          final font = rootBundle.load('assets/fonts/$file.ttf');
          await (FontLoader(family)..addFont(font)).load();
        }
      });
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await start(tester, const Size(320, 640), isPhone: true);
      await tester.pumpAndSettle();
      await reveal(tester, find.text('rdbg-1234'));
      await connect(tester, withAgent: false);
      await open(tester, AppPage.input);
      await back(tester);
      backend
        ..emit({'event': 'device', 'status': _status})
        ..emit({
          'event': 'agent',
          'agent': {..._agent, 'elevated': true},
        });
      await tester.pumpAndSettle();
      run();
      run(id: 2);
      await tester.pump(const Duration(seconds: 1));
      for (final page in pages) {
        await open(tester, page, settles: false);
        expect(find.text('Administrator').hitTestable(), findsOne);
        expect(find.text('Stop all (2)').hitTestable(), findsOne);
      }
    });

    testWidgets('a subscription is connected in the browser', (tester) async {
      await start(tester, _desktop);
      await open(tester, AppPage.settings);
      await tester.tap(find.text('Add a provider'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Claude').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue with Claude'));
      await tester.pumpAndSettle();
      expect(platform.openedUrls.single.host, 'claude.ai');
      expect(find.text('Code'), findsOne);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.settings.isAssistantReady, false);

      await state.settings.setPlan(
        Provider.claude,
        PlanTokens(
          access: 'a',
          refresh: 'r',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Your Claude subscription'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(state.settings.connected, isEmpty);
    });

    testWidgets('a server that refuses is not connected', (tester) async {
      await start(tester, _phone, isPhone: true);
      await open(tester, AppPage.settings);
      await tester.tap(find.text('Add a provider'));
      await tester.pumpAndSettle();
      final server = find.text('OpenAI-compatible');
      await tester.ensureVisible(server);
      await tester.pumpAndSettle();
      await tester.tap(server);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Write the address as'), findsOne);
      final fields = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, '192.168.1.5:1234');
      await tester.pumpAndSettle();
      expect(find.textContaining('Without https'), findsOne);
      // Tests get an error from every web request.
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('OpenAI-compatible refused'), findsOne);
      expect(state.settings.connected, isEmpty);
    });

    testWidgets('the model is changed below the message', (tester) async {
      await start(tester, _desktop);
      await state.settings.setKey(Provider.claude, 'test-key');
      await state.settings.setKey(Provider.mistral, 'test-key');
      await state.settings.setModels(Provider.mistral, [
        for (var i = 1; i <= 50; i++) ModelInfo('model-$i', 'Model $i'),
      ]);
      await open(tester, AppPage.assistant);
      await tester.tap(find.byTooltip('Choose the model'));
      await tester.pumpAndSettle();
      expect(find.text('20 more. Search to find them.'), findsOne);
      final search = find.widgetWithText(TextField, 'Search models');
      await tester.enterText(search, 'model 42');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Model 42'));
      await tester.pumpAndSettle();
      expect(state.settings.provider, Provider.mistral);
      expect(find.text('Model 42'), findsOne);

      await tester.tap(find.byTooltip('Choose the model'));
      await tester.pumpAndSettle();
      await tester.enterText(search, 'my-own');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use “my-own”'));
      await tester.pumpAndSettle();
      expect(state.settings.modelOf(Provider.mistral)!.id, 'my-own');
    });
  });

  group('chats', () {
    /// Files need real time, and what waits for them the time of the test.
    Future<void> useFiles(WidgetTester tester) async {
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    /// Two stored chats, and a new one.
    Future<void> fill(WidgetTester tester) async {
      await state.settings.setKey(Provider.claude, 'test-key');
      final folder = Directory.systemTemp.createTempSync('rdbg-ui-');
      addTearDown(() => folder.deleteSync(recursive: true));
      unawaited(state.chats.load(folder));
      await useFiles(tester);
      for (final title in ['Slow printer', 'No sound']) {
        final chat = Conversation(backend, onChanged: state.chats.save);
        unawaited(chat.say(title, state.providers.current(), client: 'DESK'));
        chat.stop();
        await useFiles(tester);
      }
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }

    Future<void> tapStored(WidgetTester tester, Finder finder) async {
      await tester.tap(finder);
      await useFiles(tester);
      await tester.pumpAndSettle();
    }

    for (final size in [_phone, _desktop]) {
      final isPhone = size == _phone;
      testWidgets('are found and opened, ${size.width}', (tester) async {
        await start(tester, size, isPhone: isPhone);
        await fill(tester);
        await open(tester, AppPage.assistant);
        expect(find.text('Recent chats'), findsOne);
        await tester.tap(find.byTooltip('Chats'));
        await tester.pumpAndSettle();
        expect(find.text('Today').hitTestable(), findsOne);
        await tester.enterText(
          find.widgetWithText(TextField, 'Search chats'),
          'printer',
        );
        await tester.pumpAndSettle();
        expect(find.text('No sound').hitTestable(), findsNothing);
        await tapStored(tester, find.text('Slow printer').hitTestable());
        expect(state.conversation.title, 'Slow printer');
        expect(find.text('Stopped.').hitTestable(), findsOne);

        await tester.tap(find.byTooltip('New chat').hitTestable());
        await tester.pumpAndSettle();
        expect(state.conversation.items, isEmpty);
        await tapStored(tester, find.text('No sound').hitTestable());
        expect(state.conversation.title, 'No sound');
      });
    }

    testWidgets('are one tap away on the first page', (tester) async {
      await start(tester, _phone, isPhone: true);
      await connect(tester);
      expect(find.text('Earlier chats'), findsNothing);
      await fill(tester);
      await tester.tap(find.text('Earlier chats').hitTestable());
      await tester.pumpAndSettle();
      await tapStored(tester, find.text('Slow printer').hitTestable());
      expect(find.text('Stopped.').hitTestable(), findsOne);

      // Back leads to the first page, and from there to the same chat.
      await back(tester);
      expect(find.text('Go on with this chat'), findsOne);
      expect(find.byTooltip('Activity').hitTestable(), findsOne);
      await tester.tap(find.text('Slow printer').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Stopped.').hitTestable(), findsOne);
      expect(state.conversation.items, hasLength(2));
    });

    testWidgets('are renamed and deleted', (tester) async {
      await start(tester, _desktop);
      await fill(tester);
      await open(tester, AppPage.assistant);
      await tester.tap(find.byTooltip('Chats'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Rename or delete').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        'Headset',
      );
      await tester.tap(find.text('Rename').last);
      await tester.pumpAndSettle();
      expect(find.text('Headset'), findsOne);

      await tester.tap(find.byTooltip('Rename or delete').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.text('Headset'), findsNothing);
      expect(state.chats.chats.single.title, 'Slow printer');
    });

    testWidgets('are not left by accident while one works', (tester) async {
      await start(tester, _desktop);
      await state.settings.setKey(Provider.claude, 'test-key');
      await open(tester, AppPage.assistant);
      unawaited(state.say('Check'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final working = state.conversation;
      await tester.tap(find.byTooltip('New chat'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      if (working.isRunning) {
        await tester.tap(find.text('Cancel'));
        await tester.pump(const Duration(seconds: 1));
        expect(state.conversation, working);
      }
      working.stop();
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('are not stored if the operator does not want it', (
      tester,
    ) async {
      await start(tester, _desktop);
      await state.settings.setKey(Provider.claude, 'test-key');
      state.settings.keepsChats = false;
      unawaited(state.say('Check'));
      state.conversation.stop();
      await tester.pump(const Duration(seconds: 3));
      expect(state.chats.chats, isEmpty);
    });
  });
}
