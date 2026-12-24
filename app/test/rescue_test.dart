import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/app_state.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/link/device_link.dart';
import 'package:rdbg_app/main.dart';
import 'package:rdbg_app/rescue/rescue.dart';
import 'package:rdbg_app/settings.dart';
import 'package:rdbg_app/ui/icons.dart';
import 'package:rdbg_app/ui/rescue_overview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_backend.dart';
import 'support/fake_rescue.dart';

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
    yield const [FoundDevice(id: '1', name: 'rdbg-1234', signal: -60)];
  }

  @override
  Future<DeviceLink> connect(FoundDevice device) async => _Link();
}

void main() {
  late FakeBackend backend;
  late FakeRescue pc;
  late AppState state;

  Future<void> settle(WidgetTester tester) async {
    // An indicator that moves never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> start(
    WidgetTester tester, {
    bool isPhone = true,
    double textScale = 1,
    Map<String, Object?> agent = rescueAgent,
    void Function(FakeRescue pc)? prepare,
  }) async {
    tester.view.physicalSize = isPhone
        ? const Size(360, 700)
        : const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({});
    backend = FakeBackend({'call_tool': (_) => 'done'});
    pc = FakeRescue(backend);
    prepare?.call(pc);
    state = AppState(
      backend: backend,
      settings: await Settings.load(MemorySecretStore()),
      platform: FakePlatform(isPhone: isPhone, bluetooth: _Bluetooth()),
    );
    await tester.pumpWidget(RdbgApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('rdbg-1234'));
    await settle(tester);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    backend.emit({'event': 'agent', 'agent': agent});
    await settle(tester);
  }

  Future<void> tapOn(WidgetTester tester, Finder target) async {
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
    await tester.pump();
    await tester.tap(target);
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final visible = find.text(text).hitTestable();
    await tapOn(
      tester,
      visible.evaluate().isEmpty ? find.text(text).last : visible.last,
    );
  }

  group('the lines of the rescue system', () {
    test('are unescaped in every field', () {
      final record = RescueRecord.parse(r'file	a\tb\\n\nc	12	more');
      expect(record.kind, 'file');
      expect(record.fields, ['a\tb\\n\nc', '12', 'more']);
      expect(record.number(1), 12);
      expect(record[7], '');
      expect(
        [for (final line in rescueSample('copy-list')) RescueRecord.parse(line)]
            .of('file')
            .map((file) => file[0]),
        ['pagefile.sys', 'Übersicht\tneu.png', 'back\\slash\nand line.txt'],
      );
    });

    test('describe the modules, and unknown ones are left out', () {
      final records = [
        for (final line in [
          ...rescueSample('modules'),
          'module	x	hologram	X	X	x	ask	a	b	c	d',
        ])
          RescueRecord.parse(line),
      ].where(RescueModule.isKnown).map(RescueModule.new);
      expect(records.map((module) => module.id), [
        'score', 'pc', 'hardware', 'health', 'disks', 'network', 'speed', //
        'memory', 'starts', 'messages', 'crashes', 'files', 'clone', 'repair',
      ]);
      expect(records.last.kind, RescueKind.repair);
      expect(records.first.kind, RescueKind.score);
      expect(records.elementAt(1).startsAlone, true);
    });

    test('words are quoted for the shell', () {
      expect(Rescue.quote('/dev/sda2'), '/dev/sda2');
      expect(Rescue.quote(r"it's $(x) `y`"), r"'it'\''s $(x) `y`'");
      expect(Rescue.quote(''), "''");
    });
  });

  group('finding the rescue system', () {
    testWidgets('no other PC gets a command', (tester) async {
      for (final agent in [
        {...rescueAgent, 'name': 'server'},
        {...rescueAgent, 'os': 'windows'},
      ]) {
        await start(tester, agent: agent);
        expect(backend.sent('follow_command'), isEmpty);
        expect(find.text('Rescue files'), findsNothing);
      }
    });

    testWidgets('a PC that is only called rescue stays as it is', (
      tester,
    ) async {
      await start(
        tester,
        prepare: (pc) => pc.answers['rescue modules'] = (const [], 127),
      );
      expect(state.rescue.phase, RescuePhase.none);
      expect(pc.commands, hasLength(1));
      expect(find.text('Rescue files'), findsNothing);
    });

    testWidgets('an older one says how to update it', (tester) async {
      await start(
        tester,
        prepare: (pc) =>
            pc.answers['rescue modules'] = (const ['Unknown word.'], 1),
      );
      expect(find.textContaining('web flasher'), findsOneWidget);
      expect(find.text('Rescue files'), findsNothing);
      expect(pc.commands, hasLength(1));
    });

    testWidgets('the app only watches and does not poll', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = rescueSample('follow-start'),
      );
      await tester.pump(const Duration(minutes: 5));
      expect(pc.commands, hasLength(2));
      final watch = backend.sent('follow_command').last;
      expect(watch['command'], 'rescue-job follow');
      expect(watch['watch'], true);
    });

    testWidgets('first checks that did not start are started', (tester) async {
      await start(tester);
      expect(pc.started, [
        for (final id in [
          'pc', 'hardware', 'health', 'disks', 'network', 'starts', //
          'messages',
        ])
          'rescue-job start $id',
      ]);
    });
  });

  group('the overview', () {
    testWidgets('names the worst result and lists the checks', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = rescueSample('follow-start'),
      );
      expect(find.text('Disk 1 is failing'), findsWidgets);
      expect(find.text('Copy its data before anything else.'), findsOneWidget);
      expect(find.text('2 disks, 5 volumes, 1 locked'), findsOneWidget);
      expect(find.text('Testing a part of the memory'), findsOneWidget);
      expect(find.text('Terminal'), findsOneWidget);
      expect(find.text('Watch and click'), findsNothing);
    });

    testWidgets('is on the side of a computer', (tester) async {
      await start(
        tester,
        isPhone: false,
        prepare: (pc) =>
            pc.state = rescueSample('follow-files-joined').sublist(0, 6),
      );
      expect(find.text('44%'), findsOneWidget);
      expect(find.text('Screen'), findsNothing);
      await tap(tester, 'Windows crashes');
      expect(find.text('Why did Windows crash'), findsOneWidget);
      expect(pc.started.last, 'rescue-job start crashes');
    });

    testWidgets('has room for large text', (tester) async {
      await start(
        tester,
        textScale: 2,
        prepare: (pc) => pc.state = rescueSample('follow-start'),
      );
      await tap(tester, 'Disk health');
      expect(tester.takeException(), isNull);
      expect(find.text('Verdict'), findsWidgets);
    });

    testWidgets('restarts only after a question', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = rescueSample('follow-start'),
      );
      await tap(tester, 'Restart');
      await tap(tester, 'Cancel');
      expect(backend.sent('operate'), isEmpty);
      await tap(tester, 'Restart');
      await tap(tester, 'Restart');
      expect('${backend.requests.last}', contains('reboot'));
    });

    testWidgets('offers no restart during a repair', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = const ['job	repair	running	3	1', 'alive'],
      );
      final before = backend.requests.length;
      await tap(tester, 'Restart');
      expect(find.text('Restart the PC?'), findsNothing);
      expect(find.text('Not during a repair'), findsNWidgets(2));
      expect(backend.requests.length, before);
    });

    testWidgets('the simulated PC is never switched off', (tester) async {
      await start(tester);
      backend.requests.clear();
      state.isSimulated = true;
      await expectLater(state.leaveRescue(restart: true), throwsA(anything));
      expect(backend.requests, isEmpty);
    });
  });

  group('a check', () {
    testWidgets('keeps its result until the next one is there', (tester) async {
      final lines = rescueSample('follow-check-again');
      final second = lines.indexOf('job	health	running	0	2');
      await start(tester, prepare: (pc) => pc.state = lines.sublist(0, second));
      await tap(tester, 'Disk health');
      expect(find.text('6203 hours'), findsOneWidget);
      pc.tell(lines.sublist(second, lines.length - 2));
      await settle(tester);
      expect(find.text('6203 hours'), findsOneWidget);
      expect(find.textContaining('Checking,'), findsOneWidget);
      pc.tell(lines.sublist(lines.length - 2));
      await settle(tester);
      expect(find.text('6203 hours'), findsNothing);
      expect(find.text('21877 hours'), findsOneWidget);
    });

    testWidgets('that never ran explains itself and starts', (tester) async {
      await start(tester);
      await tap(tester, 'Memory');
      expect(find.textContaining('takes some minutes'), findsOneWidget);
      expect(pc.started, isNot(contains('rescue-job start memory')));
      await tap(tester, 'Test');
      expect(pc.started.last, 'rescue-job start memory');
    });

    testWidgets('can be stopped or fail', (tester) async {
      await start(tester);
      await tap(tester, 'Memory');
      final lines = rescueSample('follow-memory-stopped');
      pc.tell(lines.sublist(0, lines.length - 1));
      await settle(tester);
      await tap(tester, 'Stop');
      expect(pc.commands.last, 'rescue-job stop memory');
      pc.tell([lines.last]);
      await settle(tester);
      expect(find.textContaining('stopped before'), findsOneWidget);
      pc.tell(const ['job	memory	running	0	2', 'job	memory	failed	1	2']);
      await settle(tester);
      expect(find.text('This ended without a result.'), findsOneWidget);
    });

    testWidgets('that cannot start says why', (tester) async {
      await start(tester);
      pc.answers['rescue-job start'] = (rescueSample('start-error'), 1);
      await tap(tester, 'Disk speed');
      await tap(tester, 'Measure');
      expect(
        find.text('There is no such module. rescue modules lists them.'),
        findsOneWidget,
      );
    });
  });

  group('the displays', () {
    Future<void> open(WidgetTester tester, String id) async {
      final context = tester.element(find.byType(Scaffold).last);
      openRescue(context, state.rescue.module(id)!);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: id);
    }

    Future<void> startWith(
      WidgetTester tester,
      String sample, {
      double textScale = 1,
    }) => start(
      tester,
      textScale: textScale,
      prepare: (pc) => pc.state = rescueSample(sample),
    );

    for (final isPhone in [true, false]) {
      testWidgets('show the score on a ${isPhone ? 'phone' : 'computer'}', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await start(
          tester,
          isPhone: isPhone,
          prepare: (pc) => pc.state = rescueSample('follow-displays'),
        );
        expect(find.text('Disk 1 is failing'), findsWidgets);
        expect(find.bySemanticsLabel(RegExp('0 of 100, bad')), findsOneWidget);
        expect(find.text('−80'), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp('Memory, unknown')),
          findsOneWidget,
        );
        await tapOn(tester, find.bySemanticsLabel(RegExp('0 of 100')));
        expect(find.text('Health of this PC'), findsWidgets);
        expect(find.textContaining('100 less the points'), findsOneWidget);
        expect(find.text('The battery holds only 71%'), findsOneWidget);
        await tap(tester, 'Heat');
        expect(find.textContaining('Very hot for a PC'), findsOneWidget);
        semantics.dispose();
      });
    }

    testWidgets('say when all is well', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = rescueSample('follow-healthy'),
      );
      expect(find.text('No problems found'), findsOneWidget);
      expect(find.text('100'), findsOneWidget);
      expect(find.text('8 of 8 areas checked'), findsOneWidget);
    });

    testWidgets('give no number before the first checks are over', (
      tester,
    ) async {
      await start(
        tester,
        prepare: (pc) => pc.state = [
          for (final line in rescueSample('follow-healthy'))
            if (!line.contains('\tnetwork\t')) line,
        ],
      );
      expect(find.text('Checking this PC'), findsOneWidget);
      expect(find.text('100'), findsNothing);
      expect(find.text('–'), findsOneWidget);
    });

    testWidgets('a new number replaces the old one', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = rescueSample('follow-healthy'),
      );
      pc.tell(const [
        'job\tscore\trunning\t0\t2',
        'out\tscore\t2\tscore\t95\tgood\tThe battery holds only 71%\t\t8 of 8',
      ]);
      await settle(tester);
      expect(find.text('100'), findsOneWidget);
      pc.tell(const ['job\tscore\tended\t0\t2']);
      await settle(tester);
      expect(find.text('95'), findsOneWidget);
    });

    testWidgets('disk health hides the raw values at first', (tester) async {
      await startWith(tester, 'follow-displays');
      await open(tester, 'health');
      expect(find.text('Failing'), findsOneWidget);
      expect(find.text('97% used'), findsOneWidget);
      expect(find.text('This disk does not tell its health'), findsOneWidget);
      expect(find.text('5 Reallocated Sector Ct'), findsNothing);
      await tapOn(tester, find.text('All values of the disk').first);
      expect(find.text('5 Reallocated Sector Ct'), findsOneWidget);
      expect(find.text('Percentage used'), findsNothing);
    });

    testWidgets('a disk is a map with names', (tester) async {
      await startWith(tester, 'follow-displays');
      await open(tester, 'disks');
      expect(find.text('Windows'), findsWidgets);
      expect(find.text('64% used'), findsWidgets);
      expect(find.textContaining('BitLocker, locked'), findsWidgets);
      expect(find.textContaining('Free, '), findsWidgets);
    });

    testWidgets('the network stops at the broken link', (tester) async {
      await startWith(tester, 'follow-no-address');
      await open(tester, 'network');
      expect(find.text('Nothing gave this PC an address'), findsOneWidget);
      expect(find.text('Router'), findsOneWidget);
      expect(find.byIcon(Lucide.check), findsOneWidget);
    });

    testWidgets('of speed, start entries, messages, crashes, hardware', (
      tester,
    ) async {
      await startWith(tester, 'follow-displays');
      for (final (id, words) in [
        ('speed', 'A usual NVMe SSD'),
        ('starts', 'Starts when the dongle is unplugged'),
        ('messages', 'Small mistakes in the BIOS'),
        ('crashes', '41 times since 12 Dec 2026'),
        ('hardware', '412 times charged and used'),
      ]) {
        await open(tester, id);
        expect(find.textContaining(words), findsOneWidget, reason: id);
      }
    });

    testWidgets('the memory test shows how far it is', (tester) async {
      await startWith(tester, 'follow-displays');
      await open(tester, 'memory');
      expect(find.text('7 of 18 tests'), findsOneWidget);
      expect(find.text('2 of 18 tests'), findsNothing);
      pc.tell(const ['out\tmemory\t1\tprogress\t50\t9 of 18 tests']);
      await settle(tester);
      expect(find.text('9 of 18 tests'), findsOneWidget);
    });

    testWidgets('have room for large text', (tester) async {
      await startWith(tester, 'follow-displays', textScale: 2);
      for (final module in state.rescue.checks.toList()) {
        await open(tester, module.id);
      }
      await open(tester, 'score');
      await open(tester, 'crashes');
    });
  });

  group('rescuing files', () {
    Future<void> openFolders(WidgetTester tester) async {
      await tap(tester, 'Rescue files');
      await tap(tester, 'Windows');
    }

    testWidgets('goes from the volume to the question', (tester) async {
      await start(tester);
      await tap(tester, 'Rescue files');
      expect(find.textContaining('Locked'), findsOneWidget);
      await tap(tester, 'sda3');
      expect(pc.commands.last, 'rescue-files volumes');
      await tap(tester, 'Windows');
      expect(pc.commands.last, 'rescue-copy --list /run/rescue/sda2');
      expect(find.textContaining('Copy 1 item'), findsNothing);
      await tapOn(tester, find.bySemanticsLabel('Copy Users'));
      await tapOn(tester, find.bySemanticsLabel('Copy Alte Daten (2019)'));
      await tap(tester, 'Copy 2 items');
      expect(find.text('Where to?'), findsOneWidget);
      final before = pc.started.length;
      await tap(tester, 'BACKUP');
      expect(find.text('Copy to BACKUP?'), findsOneWidget);
      await tap(tester, 'Cancel');
      expect(pc.started.length, before);
      await tap(tester, 'BACKUP');
      await tap(tester, 'Copy');
      expect(
        pc.commands.last,
        'rescue-job start files /dev/sda2 /dev/sdc1 /run/rescue/sda2/Users '
        "'/run/rescue/sda2/Alte Daten (2019)'",
      );
    });

    testWidgets('a folder contains what is in it', (tester) async {
      await start(tester);
      await openFolders(tester);
      await tapOn(tester, find.bySemanticsLabel('Copy Users'));
      await tap(tester, 'Users');
      expect(pc.commands.last, 'rescue-copy --list /run/rescue/sda2/Users');
      await tap(tester, 'pagefile.sys');
      expect(find.text('Copy 1 item'), findsOneWidget);
      await tap(tester, 'Up');
      await tapOn(tester, find.bySemanticsLabel('Copy Users'));
      expect(find.text('Copy 1 item'), findsNothing);
    });

    testWidgets('says what cannot be read', (tester) async {
      await start(tester);
      pc.answers['rescue-files open'] = (rescueSample('files-open-failed'), 1);
      await openFolders(tester);
      expect(find.textContaining('testdisk'), findsOneWidget);
      expect(find.text('Daten'), findsOneWidget);
      pc.answers.clear();
      pc.answers['rescue-copy --list'] = (rescueSample('copy-list-failed'), 1);
      await tap(tester, 'Windows');
      expect(find.text('This folder cannot be read.'), findsOneWidget);
    });

    testWidgets('an open share is a target', (tester) async {
      await start(tester);
      await openFolders(tester);
      await tapOn(tester, find.bySemanticsLabel('Copy Users'));
      await tap(tester, 'Copy 1 item');
      expect(pc.commands.last, contains('rescue-share list'));
      await tap(tester, '//nas.local/backup');
      await tap(tester, 'Copy');
      expect(
        pc.commands.last,
        'rescue-job start files /dev/sda2 //nas.local/backup '
        '/run/rescue/sda2/Users',
      );
    });

    testWidgets('the password of a share is in no command', (tester) async {
      await start(tester);
      backend.answers['share_open'] = (_) =>
          throw const BackendException('Type them again.');
      await openFolders(tester);
      await tapOn(tester, find.bySemanticsLabel('Copy Users'));
      await tap(tester, 'Copy 1 item');
      await tap(tester, 'Network share');
      Future<void> fill(int field, String text) =>
          tester.enterText(find.byType(TextField).at(field), text);
      await fill(0, 'nas');
      await tap(tester, 'Open');
      expect(find.text('Write it as //server/share.'), findsOneWidget);
      expect(backend.sent('share_open'), isEmpty);
      await fill(0, '//nas/a b');
      await fill(1, 'maria');
      await fill(2, 'Hunter-2');
      await tap(tester, 'Open');
      expect(find.text('Type them again.'), findsOneWidget);
      final password = tester.widget<TextField>(find.byType(TextField).at(2));
      expect(password.controller!.text, isEmpty);
      expect(password.obscureText, true);
      backend.answers['share_open'] = (_) => null;
      await fill(2, 'Hunter-2');
      await tap(tester, 'Open');
      expect(backend.sent('share_open').last, {
        'address': '//nas/a b',
        'user': 'maria',
        'password': 'Hunter-2',
      });
      await tap(tester, 'Copy');
      expect(
        pc.commands.last,
        "rescue-job start files /dev/sda2 '//nas/a b' /run/rescue/sda2/Users",
      );
      expect(pc.commands.join(), isNot(contains('Hunter')));
    });

    testWidgets('goes on while the link is lost', (tester) async {
      final lines = rescueSample('follow-files');
      await start(tester, prepare: (pc) => pc.state = lines.sublist(0, 6));
      await tap(tester, 'Rescue files');
      expect(find.text('Copying'), findsOneWidget);
      expect(find.textContaining('1.1 GB of 4.8 GB'), findsOneWidget);
      expect(find.textContaining('/run/rescue'), findsNothing);

      pc.loseLink();
      await settle(tester);
      expect(find.text('Copying'), findsNothing);
      final started = pc.started.length;

      pc.state = rescueSample('follow-files-joined').sublist(0, 6);
      backend.emit({
        'event': 'agent',
        'agent': {...rescueAgent, 'session': 'rescue-two'},
      });
      await settle(tester);
      expect(find.text('Copying'), findsOneWidget);
      expect(find.textContaining('2.1 GB of 4.8 GB'), findsOneWidget);
      expect(find.text('1 file left out'), findsOneWidget);

      pc.tell(rescueSample('follow-files-joined').sublist(6));
      await settle(tester);
      expect(find.text('1911 files copied'), findsOneWidget);
      expect(find.textContaining('can be unplugged now'), findsOneWidget);
      expect(find.text('the disk cannot read it'), findsOneWidget);
      expect(
        pc.started.skip(started).where((command) => command.contains('files')),
        isEmpty,
      );
      await tap(tester, 'Done');
      expect(pc.commands.last, 'rescue-files volumes');
    });

    testWidgets('stops only after a question', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = rescueSample('follow-files').sublist(0, 6),
      );
      await tap(tester, 'Rescue files');
      await tap(tester, 'Stop');
      await tap(tester, 'Cancel');
      expect(pc.commands, isNot(contains('rescue-job stop files')));
      await tap(tester, 'Stop');
      await tap(tester, 'Stop');
      expect(pc.commands.last, 'rescue-job stop files');
    });

    for (final (sample, words) in [
      ('stopped', '637 files copied'),
      ('unplugged', 'The target cannot be written. Is it still plugged in?'),
      ('too-large', 'Choose a larger disk or fewer folders.'),
    ]) {
      testWidgets('tells the end: $sample', (tester) async {
        await start(
          tester,
          prepare: (pc) => pc.state = rescueSample('follow-files-$sample'),
        );
        await tap(tester, 'Rescue files');
        expect(find.textContaining(words), findsOneWidget);
      });
    }
  });

  group('cloning a disk', () {
    Future<void> openPlan(WidgetTester tester) async {
      await tap(tester, 'Clone disk');
      await tap(tester, 'QEMU NVMe Ctrl');
      await tap(tester, 'QEMU HARDDISK');
    }

    Iterable<String> clones() =>
        pc.started.where((command) => command.contains('clone'));

    testWidgets('goes from the source to the question', (tester) async {
      await start(tester);
      await tap(tester, 'Clone disk');
      await tapOn(tester, find.textContaining('serial number pc'));
      expect(pc.commands.last, 'rescue-clone targets /dev/nvme0n1');
      await tapOn(tester, find.textContaining('serial number big'));
      expect(pc.commands.last, 'rescue-clone plan /dev/nvme0n1 /dev/sdb');
      expect(
        find.text('Everything on QEMU HARDDISK (disk 4) will be lost.'),
        findsOneWidget,
      );
      for (final part in ['Source', 'Target now', 'Target afterwards']) {
        expect(find.text(part), findsOneWidget);
      }
      expect(find.textContaining('serial number big'), findsOneWidget);
      expect(find.textContaining('same ids as the original'), findsOneWidget);

      await tap(tester, 'Clone');
      expect(find.text('Overwrite QEMU HARDDISK (disk 4)?'), findsOneWidget);
      await tap(tester, 'Cancel');
      expect(clones(), isEmpty);
      await tap(tester, 'Clone');
      await tap(tester, 'Overwrite');
      expect(
        pc.commands.last,
        'rescue-job start clone /dev/nvme0n1 /dev/sdb 0b9e13c8faba7d6f',
      );
    });

    testWidgets('each option makes a new plan', (tester) async {
      await start(tester);
      await openPlan(tester);
      final first = pc.commands.last;
      await tap(tester, 'Compare afterwards');
      expect(pc.commands.last, '$first check');
      await tap(tester, 'Use the whole target');
      expect(pc.commands.last, '$first check keep-size');
      expect(find.textContaining('This part stays free.'), findsOneWidget);
      await tap(tester, 'Copy every sector');
      await tap(tester, 'Clone');
      await tap(tester, 'Overwrite');
      // The word of the newest plan, and what it was asked with.
      expect(
        clones().single,
        endsWith('e6320404502b90b3 check keep-size everything'),
      );
    });

    testWidgets('an image goes to a share under a name', (tester) async {
      await start(tester);
      await tap(tester, 'Clone disk');
      await tapOn(tester, find.textContaining('serial number pc'));
      await tap(tester, 'Image file');
      expect(find.text('STICK'), findsOneWidget);
      await tap(tester, '//nas.local/backup');
      expect(pc.commands.last, 'rescue-copy --list /run/rescue-shares/1');
      await tap(tester, 'Users');
      await tap(tester, 'Put the image here');
      expect(find.text('QEMU NVMe Ctrl 2026-12-24.img'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'my/office');
      await tap(tester, 'Go on');
      expect(
        pc.commands.last,
        'rescue-clone plan /dev/nvme0n1 '
        '/run/rescue-shares/1/Users/my-office.img',
      );
      await tap(tester, 'Clone');
      expect(find.text('Write the image office.img?'), findsOneWidget);
      await tap(tester, 'Write');
      expect(clones(), hasLength(1));
    });

    testWidgets('an image is found on a volume', (tester) async {
      await start(tester);
      await tap(tester, 'Clone disk');
      await tap(tester, 'Image file');
      pc.answers['rescue-files open'] = (rescueSample('files-open-failed'), 1);
      await tap(tester, 'Windows');
      expect(find.textContaining('testdisk'), findsOneWidget);
      pc.answers.clear();
      await tap(tester, 'Windows');
      await tap(tester, 'pagefile.sys');
      expect(
        pc.commands.last,
        'rescue-clone targets /run/rescue/sda2/pagefile.sys',
      );
      // An image goes to a disk only.
      expect(find.text('Image file'), findsNothing);
    });

    testWidgets('a plan that is refused has no button', (tester) async {
      await start(tester);
      pc.answers['rescue-clone plan'] = (rescueSample('clone-plan-refused'), 1);
      await openPlan(tester);
      expect(find.textContaining('1.8 GB too small'), findsOneWidget);
      expect(find.text('Clone'), findsNothing);
      await tap(tester, 'Another target');
      expect(find.text('Where to?'), findsOneWidget);
    });

    testWidgets('a failing source is told at once', (tester) async {
      await start(tester);
      pc.answers['rescue-clone sources'] = (
        [
          ...rescueSample('clone-sources'),
          'note\tQEMU NVMe Ctrl (disk 1) is failing. Clone it before anything '
              'else.',
        ],
        0,
      );
      await tap(tester, 'Clone disk');
      expect(find.textContaining('is failing'), findsOneWidget);
    });

    testWidgets('shows how far it is and stops after a question', (
      tester,
    ) async {
      await start(
        tester,
        prepare: (pc) => pc.state = rescueSample('follow-clone-running'),
      );
      expect(find.textContaining(', 20%'), findsOneWidget);
      expect(find.text('Not while a disk is cloned'), findsWidgets);
      await tap(tester, 'Repair Linux');
      expect(find.text('Clone disk is running. Wait for its end.'), findsOne);
      await tap(tester, 'Show Clone disk');
      expect(
        find.text(
          '210 MB of 1013 MB, 52 MB per second, less than a minute left',
        ),
        findsOneWidget,
      );
      await tap(tester, 'Stop');
      await tap(tester, 'Cancel');
      expect(pc.commands, isNot(contains('rescue-job stop clone')));
      await tap(tester, 'Stop');
      await tap(tester, 'Stop');
      expect(pc.commands.last, 'rescue-job stop clone');

      pc.tell(const [
        'out\tclone\t3\tdone\t1062494208\t52000000\t0\t0',
        'out\tclone\t3\tfinal',
        'out\tclone\t3\tstep\tFinishing',
      ]);
      await settle(tester);
      expect(find.text('Stop'), findsNothing);
      expect(find.textContaining('Do not switch off'), findsOneWidget);
    });

    testWidgets('the comparison begins again at zero', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = [
          ...rescueSample('follow-clone-running'),
          'out\tclone\t3\tdone\t1062494208\t52000000\t0\t0',
          'out\tclone\t3\tstep\tComparing source and target',
          'out\tclone\t3\ttotal\t1062494208',
        ],
      );
      expect(find.textContaining(', 0%'), findsOneWidget);
    });

    for (final (sample, title, words) in [
      ('ready', 'The clone is ready.', 'reagentc /enable'),
      ('stopped', 'The clone is not complete', 'has no partition table'),
      ('refused', 'Nothing was cloned', 'Make a new plan.'),
    ]) {
      testWidgets('tells the end: $sample', (tester) async {
        await start(
          tester,
          prepare: (pc) => pc.state = rescueSample('follow-clone-$sample'),
        );
        await tap(tester, 'Clone disk');
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining(words), findsOneWidget);
        await tap(tester, 'Done');
        expect(pc.commands.last, 'rescue-clone sources');
      });
    }

    testWidgets('counts what could not be read', (tester) async {
      await start(
        tester,
        prepare: (pc) => pc.state = [
          ...rescueSample('follow-clone-ready'),
          'out\tclone\t3\tbad\tWindows\t2\t8192',
        ],
      );
      await tap(tester, 'Clone disk');
      expect(find.text('8 KB in 2 places'), findsOneWidget);
    });

    testWidgets('has room for large text', (tester) async {
      await start(tester, textScale: 2);
      await openPlan(tester);
      await tap(tester, 'Clone');
      await tap(tester, 'Cancel');
      await tap(tester, 'Another target');
      await tap(tester, 'Image file');
      await tap(tester, 'Network share');
      expect(find.byType(TextField), findsNWidgets(3));
    });
  });

  group('repairing Linux', () {
    testWidgets('shows the plan and asks before it writes', (tester) async {
      await start(tester);
      await tap(tester, 'Repair Linux');
      expect(find.textContaining('sda3 is locked'), findsOneWidget);
      await tap(tester, 'Debian GNU/Linux 13 (trixie)');
      expect(pc.commands.last, 'rescue-repair plan /dev/sda4');
      expect(find.textContaining('Write GRUB to the EFI'), findsOneWidget);
      await tap(tester, 'Repair');
      expect(find.textContaining('writes to the disk'), findsOneWidget);
      await tap(tester, 'Cancel');
      expect(pc.started.where((c) => c.contains('repair')), isEmpty);
      await tap(tester, 'Repair');
      await tap(tester, 'Repair');
      expect(pc.commands.last, 'rescue-job start repair /dev/sda4');
    });

    testWidgets('has no button for a plan that was refused', (tester) async {
      await start(tester);
      pc.answers['rescue-repair plan'] = (
        rescueSample('repair-plan-refused'),
        1,
      );
      await tap(tester, 'Repair Linux');
      await tap(tester, 'Debian GNU/Linux 13 (trixie)');
      expect(find.textContaining('Secure Boot is on'), findsOneWidget);
      expect(find.text('Repair'), findsNothing);
    });

    testWidgets('finds nothing', (tester) async {
      await start(tester);
      pc.answers['rescue-repair find'] = (rescueSample('repair-find-none'), 0);
      await tap(tester, 'Repair Linux');
      expect(find.text('No Linux was found on this PC.'), findsOneWidget);
    });

    testWidgets('cannot be stopped and tells how it went', (tester) async {
      final lines = rescueSample('follow-repair');
      await start(tester, prepare: (pc) => pc.state = lines.sublist(0, 4));
      await tap(tester, 'Repair Linux');
      expect(find.text('Do not switch off the PC now.'), findsOneWidget);
      expect(find.text('Stop'), findsNothing);
      pc.tell(lines.sublist(4));
      await settle(tester);
      expect(find.text('Repaired'), findsOneWidget);
    });

    for (final (sample, words) in [
      ('failed', 'GRUB could not be installed.'),
      ('refused', 'Nothing was changed.'),
    ]) {
      testWidgets('tells the end: $sample', (tester) async {
        await start(
          tester,
          prepare: (pc) => pc.state = rescueSample('follow-repair-$sample'),
        );
        await tap(tester, 'Repair Linux');
        expect(find.text('The repair did not work'), findsOneWidget);
        expect(find.textContaining(words), findsOneWidget);
      });
    }
  });
}
