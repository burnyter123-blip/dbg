// Writes pictures of the app for ../brand, with invented data:
//
//     flutter test tool/screenshots.dart

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/app_state.dart';
import 'package:rdbg_app/assistant/chat_store.dart';
import 'package:rdbg_app/assistant/providers.dart';
import 'package:rdbg_app/assistant/conversation.dart';
import 'package:rdbg_app/link/device_link.dart';
import 'package:rdbg_app/main.dart';
import 'package:rdbg_app/settings.dart';
import 'package:rdbg_app/ui/navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/fake_backend.dart';
import '../test/support/load_actions.dart';

const _output = '../brand/screens';

class _Link implements DeviceLink {
  @override
  int get payload => 244;
  @override
  Stream<Uint8List> get control => const Stream.empty();
  @override
  Stream<Uint8List> get data => const Stream.empty();
  @override
  Future<void> get closed => Completer<void>().future;
  @override
  Future<void> close() async {}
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
    yield const [FoundDevice(id: '1', name: 'rdbg-1234', signal: -52)];
  }

  @override
  Future<DeviceLink> connect(FoundDevice device) async => _Link();
}

const _agent = {
  'name': 'RECEPTION-PC',
  'os': 'windows',
  'os_version': 'Windows 11 Pro 24H2',
  'arch': 'x86_64',
  'user': 'Maria',
  'elevated': true,
  'shells': ['powershell', 'cmd'],
  'agent_version': '0.1.0',
  'session': 'one',
};

const _printers =
    'PS C:\\Users\\Maria> Get-Service Spooler\n\n'
    'Status   Name      DisplayName\n'
    '------   ----      -----------\n'
    'Stopped  Spooler   Print Spooler\n\n'
    'PS C:\\Users\\Maria> Start-Service Spooler\n'
    'PS C:\\Users\\Maria> Get-Printer | ft Name, PrinterStatus\n\n'
    'Name                 PrinterStatus\n'
    '----                 -------------\n'
    'Front desk printer          Normal\n'
    'Label printer               Normal\n\n'
    'PS C:\\Users\\Maria> ';

List<ChatItem> _chat() => [
  OperatorMessage('The front desk printer does not print. Can you check?'),
  ToolUse('run_command', const {'command': 'Get-Service Spooler'})
    ..state = ToolState.done
    ..result = 'Exit code: 0',
  AssistantText()
    ..text =
        'The print spooler was stopped, so nothing could print. I am '
        'starting it again.',
  ToolUse('run_command', const {'command': 'Start-Service Spooler'})
    ..state = ToolState.done
    ..result = 'Exit code: 0',
  AssistantText()
    ..text =
        'The spooler is running and both printers report Normal. Please '
        'print a test page.',
];

void _fillChats(AppState state) {
  final now = DateTime.now();
  for (final (index, (title, client, age)) in const [
    ('The front desk printer does not print. Can…', 'FRONT-DESK', 0),
    ('Outlook asks for the password again and again', 'OFFICE-2', 2),
    ('Clean up drive C, it is almost full', 'FRONT-DESK', 26),
    ('No sound in the meeting room', 'MEETING-ROOM', 75),
    ('Set up the new laptop for Jonas', 'LAPTOP-14', 120),
    ('Why does this PC start so slowly?', 'WORKSHOP', 300),
  ].indexed) {
    state.chats.add(
      ChatSummary(
        id: '$index',
        title: title,
        client: client,
        updated: now.subtract(Duration(hours: age)),
      ),
    );
  }
}

Future<void> _openChats(WidgetTester tester, AppState state) async {
  await tester.tap(find.byTooltip('Chats'));
  await tester.pumpAndSettle();
}

Future<void> _addProvider(WidgetTester tester, AppState state) async {
  await tester.tap(find.text('Add a provider').first);
  await tester.pumpAndSettle();
}

Future<void> _connectChatGpt(WidgetTester tester, AppState state) async {
  await _addProvider(tester, state);
  await tester.tap(find.text('ChatGPT').last);
  await tester.pumpAndSettle();
}

Future<void> _openOffice(WidgetTester tester, AppState state) async {
  await tester.tap(find.text('Install Microsoft Office'));
  await tester.pumpAndSettle();
}

/// Asks in the middle which of the apps to remove.
Future<void> _runApps(WidgetTester tester, AppState state) async {
  (state.backend as FakeBackend).answers['call_tool'] = (_) =>
      'Exit code: 0\nClipchamp|Clipchamp\nBingNews|Bing News\n'
      'Solitaire|Solitaire Collection\nXboxApp|Xbox\nPhoneLink|Phone Link\n';
  await tester.tap(find.text('Remove preinstalled apps'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Run'));
  await tester.pumpAndSettle();
  for (final app in ['Clipchamp', 'Bing News', 'Solitaire Collection']) {
    await tester.tap(find.text(app));
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    for (final (family, file) in [
      ('Geist', 'Geist'),
      ('Geist Mono', 'GeistMono'),
      ('Lucide', 'Lucide'),
      ('Logos', 'Logos'),
    ]) {
      final loader = FontLoader(family)
        ..addFont(rootBundle.load('assets/fonts/$file.ttf'));
      await loader.load();
    }
  });

  Future<void> save(WidgetTester tester, String name, double ratio) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('picture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: ratio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_output).create(recursive: true);
      await File(
        '$_output/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  Future<void> show(
    WidgetTester tester, {
    required String name,
    required bool isPhone,
    required bool isDark,
    required AppPage page,
    bool withChat = false,
    Future<void> Function(WidgetTester tester, AppState state)? prepare,
  }) async {
    final size = isPhone ? const Size(400, 860) : const Size(1280, 800);
    debugDisableShadows = false;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = isDark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    SharedPreferences.setMockInitialValues({});
    var reads = 0;
    final backend = FakeBackend({
      'call_tool': (_) => 'done',
      'new_token': (_) => 't' * 43,
      'session_open': (_) => 7,
      'session_read': (_) => reads++ == 0
          ? {'text': _printers, 'ended': false}
          : Completer<Object?>().future,
      'list_directory': (_) => [
        for (final folder in ['Desktop', 'Documents', 'Downloads', 'Pictures'])
          {
            'name': folder,
            'directory': true,
            'size': 0,
            'modified': 1791968400,
          },
        {
          'name': 'printer-driver.exe',
          'directory': false,
          'size': 48 << 20,
          'modified': 1791968400,
        },
      ],
      ...screenAnswers(),
    });
    final state = AppState(
      backend: backend,
      settings: await Settings.load(MemorySecretStore()),
      platform: FakePlatform(isPhone: isPhone, bluetooth: _Bluetooth())
        ..window = isPhone ? null : FakeWindow(),
      claudeEndpoint: Uri.parse('http://127.0.0.1:9/'),
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('picture'),
        child: RdbgApp(state: state),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('rdbg-1234'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    backend.emit({
      'event': 'device',
      'status': {
        'os': 'windows',
        'layout': 'us',
        'agent_connected': true,
        'msc_image': 'agent',
        'firmware': '0.1.0',
        'sd_present': true,
      },
    });
    backend.emit({'event': 'agent', 'agent': _agent});
    await tester.pumpAndSettle();
    await loadActions(tester, state);
    if (page == AppPage.assistant || withChat) {
      await state.settings.setKey(Provider.claude, 'test-key');
      state.conversation
        ..title = 'The front desk printer does not print. Can you check?'
        ..items.addAll(_chat());
      _fillChats(state);
      final button = isPhone
          ? find.byTooltip('Ask the assistant')
          : find.byTooltip('Open the assistant');
      await tester.tap(button.first);
      await tester.pumpAndSettle();
    }
    if (page != AppPage.assistant && page != AppPage.first) {
      final gear = find.byTooltip(page.title).hitTestable();
      await tester.tap(
        gear.evaluate().isEmpty ? find.text(page.title).first : gear.first,
      );
      await tester.pumpAndSettle();
    }
    if (page == AppPage.terminal) {
      await tester.tap(find.text('Open PowerShell'));
      await tester.pumpAndSettle();
    }
    await prepare?.call(tester, state);
    // Nothing is chosen or blinks.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await save(tester, name, isPhone ? 3 : 2);
    await tester.pumpWidget(const SizedBox());
    debugDisableShadows = true;
  }

  for (final isDark in [false, true]) {
    testWidgets('phone home with a chat $isDark', (tester) async {
      await show(
        tester,
        name: 'phone-home-chat-${isDark ? 'dark' : 'light'}',
        isPhone: true,
        isDark: isDark,
        page: AppPage.first,
        withChat: true,
        prepare: (tester, state) async {
          await tester.tap(find.byTooltip('Back').hitTestable());
          await tester.pumpAndSettle();
        },
      );
    });
    final theme = isDark ? 'dark' : 'light';
    for (final page in [
      AppPage.first,
      AppPage.terminal,
      AppPage.files,
      AppPage.assistant,
    ]) {
      final title = page == AppPage.first ? 'home' : page.name;
      testWidgets('phone $title $theme', (tester) async {
        await show(
          tester,
          name: 'phone-$title-$theme',
          isPhone: true,
          isDark: isDark,
          page: page,
        );
      });
    }
    for (final isPhone in [true, false]) {
      final device = isPhone ? 'phone' : 'desktop';
      testWidgets('$device actions $theme', (tester) async {
        await show(
          tester,
          name: '$device-actions-$theme',
          isPhone: isPhone,
          isDark: isDark,
          page: AppPage.actions,
        );
      });
      testWidgets('$device action $theme', (tester) async {
        await show(
          tester,
          name: '$device-action-$theme',
          isPhone: isPhone,
          isDark: isDark,
          page: AppPage.actions,
          prepare: _openOffice,
        );
      });
      testWidgets('$device run $theme', (tester) async {
        await show(
          tester,
          name: '$device-run-$theme',
          isPhone: isPhone,
          isDark: isDark,
          page: AppPage.actions,
          prepare: _runApps,
        );
      });
    }
    for (final isPhone in [true, false]) {
      final device = isPhone ? 'phone' : 'desktop';
      for (final (name, page, prepare) in [
        ('chats', AppPage.assistant, _openChats),
        ('connect', AppPage.settings, _connectChatGpt),
      ]) {
        testWidgets('$device $name $theme', (tester) async {
          await show(
            tester,
            name: '$device-$name-$theme',
            isPhone: isPhone,
            isDark: isDark,
            page: page,
            prepare: prepare,
          );
        });
      }
    }
    testWidgets('desktop $theme', (tester) async {
      await show(
        tester,
        name: 'desktop-$theme',
        isPhone: false,
        isDark: isDark,
        page: AppPage.terminal,
        withChat: true,
      );
    });
  }
}
