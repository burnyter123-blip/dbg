import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/app_state.dart';
import 'package:rdbg_app/catalog.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/core/native.dart';
import 'package:rdbg_app/core/rust_core.dart';
import 'package:rdbg_app/link/simulated_link.dart';
import 'package:rdbg_app/rescue/rescue.dart';
import 'package:rdbg_app/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_backend.dart';

/// The app's state over the real Rust library, the simulated device and a real
/// agent on this computer.
void main() {
  late RustCore core;
  late AppState state;

  setUpAll(() async {
    final build = await Process.run('cargo', [
      'build',
      '--package=rdbg-app-core',
      '--features=http,simulator',
    ], workingDirectory: '../rdbg');
    if (build.exitCode != 0) fail(build.stderr as String);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final native = NativeLibrary(
      DynamicLibrary.open('../rdbg/target/debug/librdbg_app_core.so'),
    );
    core = RustCore(native);
    state = AppState(
      backend: core,
      settings: await Settings.load(MemorySecretStore()),
      platform: FakePlatform(),
      simulator: SimulatedTransport(native, speed: 0),
    );
  });

  tearDown(() async {
    await state.disconnect();
    await pumpEventQueue();
    await core.close();
  });

  Future<void> until(bool Function() condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) fail('timed out');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> connect() async {
    final device = (await state.simulator!.scan().first).single;
    await state.connect(state.simulator!, device);
    await until(() => state.status != null && state.catalog != null);
  }

  Future<void> startAgent() async {
    await connect();
    await core.operate('fire_payload', {'system': 'ubuntu', 'admin': false});
    await until(() => state.agent != null);
  }

  test('device tools change the status', () async {
    await connect();
    expect(state.isSimulated, true);
    await state.choose(PcChoice(state.catalog!.find('debian')!, null));
    await core.operate('set_layout', {'layout': 'us'});
    await until(() => state.status!.layout == 'us');
    expect(state.status!.os, 'linux');
    await core.call('live_input', {'text': 'x' * 1200});
    await expectLater(
      core.call('live_input', {
        'keys': ['nonsense'],
      }),
      throwsA(isA<BackendException>()),
    );
  });

  test('commands, sessions and files work through the device', () async {
    await startAgent();
    expect(state.agent!.session, isNotEmpty);
    expect(
      await core.operate('run_command', {'command': 'echo over the device'}),
      contains('over the device'),
    );
    expect(state.activity.first.state, ActivityState.done);
    expect(state.activity.first.source, 'operator');

    final folder = await Directory.systemTemp.createTemp('rdbg_app_test');
    addTearDown(() => folder.delete(recursive: true));
    final local = File('${folder.path}/local');
    await local.writeAsBytes([for (var i = 0; i < 40000; i++) i & 0xff]);
    await core.operate('upload', {
      'local_path': local.path,
      'remote_path': '${folder.path}/remote',
    });
    expect(
      await File('${folder.path}/remote').readAsBytes(),
      await local.readAsBytes(),
    );
    final entries =
        await core.call('list_directory', {'path': folder.path}) as List;
    expect(
      {for (final entry in entries.cast<Map>()) entry['name']: entry['size']},
      {'local': 40000, 'remote': 40000},
    );

    final session = await core.call('session_open', {'shell': 'sh'});
    await core.call('session_write', {
      'session': session,
      'input': 'echo \$((40+2))\r',
    });
    var output = '';
    while (!output.contains('42')) {
      final read =
          await core.call('session_read', {'session': session, 'wait_ms': 1000})
              as Map;
      output += read['text'] as String;
    }
    await core.call('session_close', {'session': session});
  });

  test('Claude cannot use the screen while it is switched off', () async {
    await startAgent();
    expect([
      for (final tool in core.tools) tool['name'],
    ], containsAll(['screenshot', 'pointer']));
    for (final name in ['screenshot', 'pointer']) {
      await expectLater(
        core.tool('assistant', name, {'action': 'move', 'x': 0, 'y': 0}).result,
        throwsA(
          isA<BackendException>().having(
            (problem) => problem.message,
            'message',
            contains('not allowed'),
          ),
        ),
      );
    }
  });

  test('stop everything ends a command', () async {
    await startAgent();
    final command = core.tool('assistant', 'run_command', {
      'command': 'sleep 60',
    });
    final failure = expectLater(
      command.result,
      throwsA(isA<BackendException>()),
    );
    await until(() => state.running.isNotEmpty);
    state.stopEverything();
    await failure;
    await until(() => state.running.isEmpty);
    expect(state.activity.first.state, ActivityState.stopped);
  });

  test('the connection can be made again', () async {
    await startAgent();
    await state.disconnect();
    await until(() => state.phase == LinkPhase.disconnected);
    expect(state.agent, isNull);
    expect(state.problem, isNull);
    await startAgent();
  });

  test('files are rescued through the device', () async {
    await connect();
    await core.operate('set_msc_image', {'image': 'rescue'});
    final rescue = state.rescue;
    await until(() => rescue.isReady && !rescue.isLooking);
    expect(rescue.worst!.isBad, true);
    expect(rescue.tools, hasLength(4));

    final files = rescue.ofKind(RescueKind.files)!;
    final (:records, code: _) = await rescue.run('rescue-files targets x');
    await rescue.start(files, [
      '/dev/nvme0n1p2',
      records.newest('volume')![0],
      "/run/rescue/nvme0n1p2/Users/it's here",
    ]);
    await until(() => rescue.isRunning(files));
    await expectLater(
      rescue.start(files, ['a', 'b', 'c']),
      throwsA(isA<BackendException>()),
    );
    await until(() => rescue.job(files)?.state == 'ended');
    expect(rescue.job(files)!.records.newest('finished'), isNotNull);
    expect(state.running, isEmpty);
    expect(state.activity.where((entry) => entry.isWatching), hasLength(1));
  });

  test('a disk is cloned to a share through the device', () async {
    await connect();
    await core.operate('set_msc_image', {'image': 'rescue'});
    final rescue = state.rescue;
    await until(() => rescue.isReady && !rescue.isLooking);
    await expectLater(
      rescue.openShare('//nas/backup', 'maria', 'wrong'),
      throwsA(isA<BackendException>()),
    );
    await rescue.openShare('//nas/backup', 'maria', 'Hunter-2');
    final (records: shares, code: _) = await rescue.run('rescue-share list');
    expect(shares.newest('share')![0], '//nas/backup');
    expect(
      state.activity.map((entry) => '${entry.arguments}').join(),
      isNot(contains('Hunter')),
    );

    final clone = rescue.ofKind(RescueKind.clone)!;
    final (records: plan, code: _) = await rescue.run(
      'rescue-clone plan /dev/nvme0n1 /dev/sdc',
    );
    await rescue.start(clone, [
      '/dev/nvme0n1',
      '/dev/sdc',
      plan.newest('agree')![0],
    ]);
    await until(() => rescue.writing == clone);
    await expectLater(
      rescue.start(rescue.ofKind(RescueKind.repair)!, ['/dev/nvme0n1p3']),
      throwsA(isA<BackendException>()),
    );
    await rescue.stop(clone);
    await until(() => rescue.job(clone)?.state == 'stopped');
    expect(rescue.job(clone)!.records.newest('incomplete'), isNotNull);
    expect(rescue.writing, isNull);
  });

  test('the MCP server follows the settings', () async {
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    state.settings.mcpPort = free.port;
    await free.close();
    await state.startMcp();
    expect(state.mcpProblem, isNull);

    Future<int> status(String? token) async {
      final client = HttpClient();
      final request = await client.postUrl(
        Uri.parse('http://127.0.0.1:${state.settings.mcpPort}/mcp'),
      );
      request.headers.contentType = ContentType.json;
      if (token != null) {
        request.headers.set('authorization', 'Bearer $token');
      }
      request.write(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'}));
      final response = await request.close();
      client.close(force: true);
      return response.statusCode;
    }

    final token = state.settings.mcpToken!;
    expect(await status(null), 401);
    expect(await status(token), 200);
    expect(state.mcpCommand(showToken: false), isNot(contains(token)));
    await state.renewMcpToken();
    expect(await status(token), 401);
    expect(await status(state.settings.mcpToken), 200);
    await state.stopMcp();
    await expectLater(status(token), throwsA(isA<SocketException>()));
  });
}
