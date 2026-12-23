import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/app_state.dart';
import 'package:rdbg_app/assistant/conversation.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/link/device_link.dart';
import 'package:rdbg_app/main.dart';
import 'package:rdbg_app/settings.dart';
import 'package:rdbg_app/screen/remote_screen.dart';
import 'package:rdbg_app/ui/assistant_page.dart';
import 'package:rdbg_app/ui/screen_surface.dart';
import 'package:rdbg_app/ui/theme.dart';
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

/// A device that asks for a passkey.
class _Bluetooth extends NoBluetooth {
  int? passkey;
  LinkException? problem;

  @override
  Stream<List<FoundDevice>> scan() => switch (problem) {
    final problem? => Stream.error(problem),
    null => Stream.value(const [
      FoundDevice(id: '1', name: 'rdbg-1234', signal: -60),
    ]),
  };

  @override
  Future<DeviceLink> connect(FoundDevice device, PasskeyPrompt ask) async {
    passkey = await ask();
    if (passkey == null) throw const LinkException('Pairing was cancelled.');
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
  'session_code': 'ABCD-EFGH',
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
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    backend = FakeBackend({
      'payloads': (_) => {
        'payloads': [
          {'id': 'windows-run', 'name': 'Start rdbg (Win+R)', 'os': 'windows'},
          {'id': 'linux-run', 'name': 'Start rdbg (Alt+F2)', 'os': 'linux'},
        ],
      },
      'list_directory': (_) => [
        {'name': 'notes.txt', 'directory': false, 'size': 2048, 'modified': 0},
        {'name': 'Documents', 'directory': true, 'size': 0, 'modified': 0},
      ],
      'call_tool': (params) => 'done',
      'new_token': (_) => 't' * 43,
      ...screenAnswers(),
    });
    bluetooth = _Bluetooth();
    platform = FakePlatform(isPhone: isPhone, bluetooth: bluetooth);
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

  /// The picture of the connection moves for as long as the scan runs.
  Future<void> scan(WidgetTester tester) async {
    await tester.tap(find.text('Scan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> connect(WidgetTester tester) async {
    await scan(tester);
    await reveal(tester, find.widgetWithText(FilledButton, 'Pair'));
    await tester.tap(find.widgetWithText(FilledButton, 'Pair'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).last, '012 345');
    await tester.tap(find.widgetWithText(FilledButton, 'Pair').last);
    await tester.pumpAndSettle();
    backend
      ..emit({'event': 'device', 'status': _status})
      ..emit({'event': 'agent', 'agent': _agent});
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String page) async {
    final byTooltip = find.byTooltip(page);
    await tester.tap(
      byTooltip.evaluate().isNotEmpty ? byTooltip.first : find.text(page).first,
    );
    await tester.pumpAndSettle();
  }

  for (final (name, size) in [('phone', _phone), ('desktop', _desktop)]) {
    testWidgets('every page fits at $name width', (tester) async {
      await start(tester, size);
      await connect(tester);
      expect(bluetooth.passkey, 12345);
      expect(state.phase, LinkPhase.connected);
      expect(find.text('ABCD-EFGH'), findsOneWidget);
      expect(find.text('Start rdbg (Win+R)'), findsOneWidget);
      expect(find.text('Start rdbg (Alt+F2)'), findsNothing);
      for (final page in [
        'Shell',
        'Files',
        'Screen',
        'Input',
        'Assistant',
        'Activity',
        'Settings',
      ]) {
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

  testWidgets('the payload button names system and keyboard', (tester) async {
    await start(tester, _phone);
    await connect(tester);
    backend.answers['call_tool'] = (_) =>
        throw const BackendException('Caps Lock is on at the PC');
    await reveal(tester, find.text('Type on Windows, German keyboard'));
    await tester.tap(find.text('Type on Windows, German keyboard'));
    await tester.pumpAndSettle();
    expect(
      find.text('The device refused: Caps Lock is on at the PC'),
      findsOneWidget,
    );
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
      'status': {..._status, 'layout': 'us'},
    });
    await tester.pumpAndSettle();
    expect(find.text('Type on Windows, US keyboard'), findsOneWidget);
  });

  testWidgets('without the simulator the app does not mention it', (
    tester,
  ) async {
    await start(tester, _desktop);
    expect(find.textContaining('imulated'), findsNothing);
  });

  testWidgets('a cancelled pairing is explained', (tester) async {
    await start(tester, _phone);
    await scan(tester);
    await reveal(tester, find.widgetWithText(FilledButton, 'Pair'));
    await tester.tap(find.widgetWithText(FilledButton, 'Pair'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Pairing was cancelled.'), findsOneWidget);
  });

  testWidgets('deleting asks first', (tester) async {
    await start(tester, _phone);
    await connect(tester);
    await open(tester, 'Files');
    await tester.tap(find.byTooltip('Actions for notes.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text(r'Delete ~\notes.txt from the client?'), findsOneWidget);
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
    await open(tester, 'Input');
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
    await open(tester, 'Input');
    final pad = find.textContaining('Drag to move the pointer');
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
    backend.emit({
      'event': 'activity',
      'id': 1,
      'state': 'running',
      'source': 'mcp',
      'tool': 'run_command',
      'arguments': {'command': 'dir'},
    });
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Stop'));
    expect(backend.requests.last.$1, 'stop_all');
  });

  testWidgets('Enter sends the whole message', (tester) async {
    await start(tester, _desktop);
    await state.settings.setApiKey('test-key');
    await open(tester, 'Assistant');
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
    await open(tester, 'Settings');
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
      await open(tester, 'Screen');
      state.screen.decode = fakeDecode;
      await tester.tap(find.text('Show the screen'));
      await tester.pumpAndSettle();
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
      await open(tester, 'Screen');
      expect(find.textContaining('The Input page works without it'), findsOne);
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
      await tester.tap(find.byTooltip('Show the whole screen'));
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
      await open(tester, 'Files');
      expect(pointer().last, (0, 0));
      expect(backend.sent('screen_stop'), hasLength(1));
      await finger.up();
      await open(tester, 'Screen');
      expect(state.screen.phase, ScreenPhase.running);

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
      await tester.pumpAndSettle();
      expect(state.screen.phase, ScreenPhase.running);

      await open(tester, 'Files');
      lifecycle([...away, ...back]);
      await tester.pumpAndSettle();
      expect(state.screen.phase, ScreenPhase.off);

      await open(tester, 'Screen');
      await tester.tap(find.byTooltip('Stop the view'));
      await tester.pumpAndSettle();
      await open(tester, 'Files');
      await open(tester, 'Screen');
      expect(find.text('Show the screen'), findsOne);
    });

    testWidgets('full screen ends with back and with the connection', (
      tester,
    ) async {
      await show(tester, _phone, isPhone: true);
      await tester.tap(find.byTooltip('Full screen'));
      tester.view.physicalSize = const Size(700, 360);
      await tester.pumpAndSettle();
      expect(find.text('rdbg-1234'), findsNothing);
      await tester.tap(find.byTooltip('Keyboard'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await tester.pumpAndSettle();
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('rdbg-1234'), findsOne);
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
      expect(find.textContaining('1.5 fps,  2.0 KB/s'), findsOne);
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
      await open(tester, 'Screen');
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
    await open(tester, 'Settings');
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(state.settings.screenAccess, true);
    expect(backend.sent('set_screen_access').last, {'allowed': true});
    expect(state.conversation.hasTool('screenshot'), true);
    expect(state.conversation.hasTool('pointer'), true);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(backend.sent('set_screen_access').last, {'allowed': false});
    expect(state.conversation.hasTool('pointer'), false);
  });

  testWidgets('a picture in the chat can be enlarged', (tester) async {
    await start(tester, _phone, isPhone: true);
    await state.settings.setApiKey('test-key');
    state.conversation.items.add(
      ToolUse('screenshot', const {})
        ..state = ToolState.done
        ..pictures = [ToolPicture('image/png', onePixel)],
    );
    await open(tester, 'Assistant');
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
    for (final page in ['Shell', 'Files', 'Screen', 'Input', 'Assistant']) {
      await tester.tap(find.byTooltip(page).first);
      await tester.pump(const Duration(seconds: 1));
      final rights = find.text('administrator').hitTestable();
      expect(rights, findsOne);
      expect(tester.widget<Text>(rights).overflow, isNull);
      expect(find.widgetWithText(TextButton, 'Stop').hitTestable(), findsOne);
    }
  });

  testWidgets('the connection leads to the Device page', (tester) async {
    await start(tester, _phone, isPhone: true);
    await connect(tester);
    await open(tester, 'Files');
    expect(find.text('ABCD-EFGH'), findsNothing);
    await tester.tap(find.text('rdbg-1234'));
    await tester.pumpAndSettle();
    expect(find.text('ABCD-EFGH'), findsOne);
  });

  testWidgets('nothing moves when animations are switched off', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await start(tester, _phone, isPhone: true);
    await tester.tap(find.text('Scan'));
    await tester.pump();
    expect(find.text('Stop scanning'), findsOne);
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
    Iterable<bool> blurs() => tester
        .widgetList<BackdropFilter>(find.byType(BackdropFilter))
        .map((filter) => filter.enabled);
    expect(blurs(), everyElement(false));
    await connect(tester);
    expect(blurs(), [false, true]);
    await tester.drag(find.text('Start the agent'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(blurs(), [true, true]);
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
      final colors = theme.colorScheme;
      final states = theme.extension<StateColors>()!;
      for (final (text, surface) in [
        for (final surface in [
          colors.surface,
          colors.surfaceContainer,
          colors.surfaceContainerHigh,
        ]) ...[
          (colors.onSurface, surface),
          (colors.onSurfaceVariant, surface),
          (colors.primary, surface),
          (states.bad, surface),
        ],
        (colors.onPrimary, colors.primary),
        (colors.onPrimaryContainer, colors.primaryContainer),
        (colors.onSurface, colors.primaryContainer),
        (colors.onSurfaceVariant, colors.primaryContainer),
        (colors.onError, colors.error),
        (states.bad, states.badContainer),
        (colors.onSurface, states.badContainer),
        (states.onElevated, states.elevated),
        (states.onSimulated, states.simulated),
        (states.onCard, states.cardTop),
        (states.onCardMuted, states.cardTop),
        (states.cardBottom, states.onCard),
        (states.onCard, Color.lerp(states.cardTop, states.onCard, 0.14)!),
      ]) {
        expect(
          contrast(text, surface),
          greaterThanOrEqualTo(4.5),
          reason: '$brightness: $text on $surface',
        );
      }
      for (final dot in [states.good, states.busy, states.bad, states.off]) {
        expect(contrast(dot, colors.surfaceContainer), greaterThanOrEqualTo(3));
      }
    }
  });

  group('on a phone', () {
    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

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
      await open(tester, 'Settings');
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
      expect(find.text('Scan').hitTestable(), findsOne);
    });

    testWidgets('a text field stays above the on-screen keyboard', (
      tester,
    ) async {
      await start(tester, _phone, isPhone: true);
      await connect(tester);
      await open(tester, 'Input');
      final field = find.byType(TextField).hitTestable();
      await reveal(tester, find.text('Text to type on the client'));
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
      for (final page in [
        'Device',
        'Shell',
        'Files',
        'Screen',
        'Input',
        'Assistant',
        'Activity',
        'Settings',
      ]) {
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
      for (final size in [const Size(800, 360), const Size(640, 340), _phone]) {
        tester.view.physicalSize = size;
        for (final page in [
          'Device',
          'Shell',
          'Files',
          'Screen',
          'Input',
          'Assistant',
          'Activity',
          'Settings',
        ]) {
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
      await open(tester, 'Files');
      expect(find.text('notes.txt'), findsOne);
    });

    testWidgets('rotation keeps what is on the page', (tester) async {
      await start(tester, _phone, isPhone: true);
      await connect(tester);
      await open(tester, 'Shell');
      await tester.enterText(find.byType(TextField).first, 'ipconfig');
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
      await open(tester, 'Settings');
      await back(tester);
      expect(find.text('Scan'), findsOne);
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
      bluetooth.problem = const PermissionException('Not allowed.');
      await tester.tap(find.text('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Not allowed.'), findsOne);
      await tester.tap(find.textContaining('app settings'));
      expect(platform.settingsOpened, 1);
    });

    testWidgets('there is no MCP server', (tester) async {
      await start(tester, _phone, isPhone: true);
      await open(tester, 'Settings');
      expect(find.textContaining('MCP'), findsNothing);
    });
  });
}
