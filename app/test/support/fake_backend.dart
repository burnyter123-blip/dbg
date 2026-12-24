import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/link/device_link.dart';
import 'package:rdbg_app/platform/app_window.dart';
import 'package:rdbg_app/platform/platform_services.dart';
import 'package:rdbg_app/settings.dart';

typedef Answer = FutureOr<Object?> Function(Map<String, Object?> params);

/// Answers requests from [answers] and records them.
class FakeBackend implements Backend {
  FakeBackend([Map<String, Answer>? answers])
    : answers = {'catalog': (_) => _catalog, ...?answers};

  /// The real one of the core.
  static final _catalog = jsonDecode(
    File('../rdbg/crates/rdbg-app-core/catalog.json').readAsStringSync(),
  );

  final Map<String, Answer> answers;
  final requests = <(String, Map<String, Object?>)>[];
  final _events = StreamController<Map<String, Object?>>.broadcast(sync: true);
  DeviceLink? link;

  final _pictures = StreamController<ScreenPicture>.broadcast(sync: true);

  void emit(Map<String, Object?> event) => _events.add(event);
  void show(ScreenPicture picture) => _pictures.add(picture);

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  @override
  Stream<ScreenPicture> get pictures => _pictures.stream;

  @override
  String get instructions => 'Fake instructions.';

  @override
  final List<Map<String, Object?>> tools = [
    {
      'name': 'run_command',
      'description': 'Run a command.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'command': {'type': 'string'},
        },
        'required': ['command'],
      },
      'annotations': {'readOnlyHint': false},
    },
  ];

  static Map<String, Object?> simpleTool(String name) => {
    'name': name,
    'description': 'Does $name.',
    'inputSchema': {'type': 'object'},
  };

  /// The parameters of every request of [method] so far.
  List<Map<String, Object?>> sent(String method) => [
    for (final (name, params) in requests)
      if (name == method) params,
  ];

  @override
  void attach(DeviceLink link) => this.link = link;

  @override
  PendingCall request(String method, [Map<String, Object?> params = const {}]) {
    requests.add((method, params));
    final stopped = Completer<Object?>();
    final answer = answers[method];
    final result = answer == null
        ? Future<Object?>.value()
        : Future<Object?>.sync(() => answer(params));
    return PendingCall(Future.any([result, stopped.future]), () {
      if (!stopped.isCompleted) {
        stopped.completeError(const BackendException('stopped'));
      }
    });
  }
}

class MemorySecretStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String name) async => values[name];

  @override
  Future<void> write(String name, String? value) async {
    if (value == null) {
      values.remove(name);
    } else {
      values[name] = value;
    }
  }
}

class NoBluetooth implements DeviceTransport {
  @override
  Stream<List<FoundDevice>> scan() =>
      Stream.error(const LinkException('No Bluetooth adapter.'));

  @override
  Future<DeviceLink> connect(FoundDevice device) =>
      throw const LinkException('No Bluetooth adapter.');

  @override
  Future<void> forget(FoundDevice device) async {}
}

class FakeWindow implements AppWindow {
  final calls = <String>[];

  @override
  final ValueNotifier<WindowShape> shape = ValueNotifier(WindowShape.floating);
  @override
  void move() => calls.add('move');
  @override
  void minimize() => calls.add('minimize');
  @override
  void toggleMaximized() => calls.add('toggleMaximized');
  @override
  void close() => calls.add('close');
}

class FakePlatform implements PlatformServices {
  FakePlatform({this.isPhone = false, DeviceTransport? bluetooth})
    : _bluetooth = bluetooth ?? NoBluetooth();

  final DeviceTransport _bluetooth;

  @override
  final bool isPhone;
  @override
  bool get offersMcpServer => !isPhone;

  @override
  AppWindow? window;

  final disconnects = StreamController<void>.broadcast();
  final connections = <String?>[];
  String? connectionNote;
  int settingsOpened = 0;
  PickedFile? file;
  Destination? destination;

  @override
  DeviceTransport createBluetooth() => _bluetooth;

  @override
  Future<PickedFile?> pickFile() async => file;

  @override
  Future<Destination?> pickDestination(String name) async => destination;

  @override
  Future<String?> connectionStarted(String device) async {
    connections.add(device);
    return connectionNote;
  }

  @override
  Future<void> connectionEnded() async => connections.add(null);

  @override
  Stream<void> get disconnectRequests => disconnects.stream;

  final openedUrls = <Uri>[];
  bool isSecret = false;

  @override
  Future<void> setSecret(bool isSecret) async => this.isSecret = isSecret;

  /// Empty for every test.
  late final data = Directory.systemTemp.createTempSync('rdbg-test-');

  /// Never arrives: in the time of a test nothing is read from files, and the
  /// asset bundle would keep waiting for it. See `loadActions`.
  @override
  Future<Directory> dataDirectory() => Completer<Directory>().future;

  @override
  Future<void> openAppSettings() async => settingsOpened++;

  @override
  Future<void> openUrl(Uri url) async => openedUrls.add(url);
}

/// Two monitors, and a live view that shows what is asked for.
Map<String, Answer> screenAnswers() => {
  'screens': (_) => [clientScreen(0), clientScreen(1)],
  'screen_start': (params) {
    final area =
        params['area'] ?? {'x': 0, 'y': 0, 'width': 1920, 'height': 1080};
    return {
      'width': params['max_width'],
      'height': params['max_height'],
      'area': area,
      'screen': clientScreen(params['screen'] as int),
    };
  },
};

Map<String, Object?> clientScreen(int index) => {
  'index': index,
  'name': 'Monitor ${index + 1}',
  'x': index * 1920,
  'y': 0,
  'width': 1920,
  'height': 1080,
  'primary': index == 0,
};

/// A PNG in base64.
const onePixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ'
    '/pLvAAAAAElFTkSuQmCC';

ScreenPicture emptyPicture(int width) =>
    ScreenPicture(width, 1, Uint8List(width * 4));

/// Real decoding does not finish in a widget test.
Future<ui.Image> fakeDecode(ScreenPicture picture) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  return recorder.endRecording().toImageSync(picture.width, picture.height);
}
