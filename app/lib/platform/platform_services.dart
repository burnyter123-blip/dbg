import 'dart:io';

import 'package:file_selector/file_selector.dart' as selector;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../link/bluez_link.dart';
import '../link/device_link.dart';
import '../link/windows_link.dart';
import 'android_services.dart';
import 'app_window.dart';
import 'speech.dart';

abstract interface class PlatformServices {
  DeviceTransport createBluetooth();

  AppWindow? get window;

  SpeechInput? get speech;

  bool get isPhone;

  bool get offersMcpServer;

  Future<PickedFile?> pickFile();

  Future<Destination?> pickDestination(String name);

  Future<String?> connectionStarted(String device);
  Future<void> connectionEnded();

  Stream<void> get disconnectRequests;

  Future<void> openAppSettings();

  Future<Directory> dataDirectory();

  Future<void> setSecret(bool isSecret);

  Future<void> openUrl(Uri url);
}

abstract interface class PickedFile {
  String get name;

  int? get size;

  Future<String> open();

  Future<void> close();
}

abstract interface class Destination {
  String get path;

  Future<void> finish({required bool success});
}

PlatformServices platformServices() => switch (Platform.operatingSystem) {
  'linux' => LinuxServices(),
  'windows' => WindowsServices(),
  'android' => AndroidServices(),
  'ios' => IosServices(),
  'macos' => MacServices(),
  final other => throw UnsupportedError('No platform services for $other'),
};

abstract class _ComputerServices implements PlatformServices {
  @override
  SpeechInput? get speech => null;

  @override
  bool get isPhone => false;

  @override
  bool get offersMcpServer => true;

  @override
  Future<PickedFile?> pickFile() async {
    final file = await selector.openFile();
    if (file == null) return null;
    return _LocalFile(file.path, await File(file.path).length());
  }

  @override
  Future<Destination?> pickDestination(String name) async {
    final location = await selector.getSaveLocation(suggestedName: name);
    return location == null ? null : _LocalDestination(location.path);
  }

  @override
  Future<String?> connectionStarted(String device) async => null;

  @override
  Future<void> connectionEnded() async {}

  @override
  Stream<void> get disconnectRequests => const Stream.empty();

  @override
  Future<void> openAppSettings() async {}

  @override
  Future<Directory> dataDirectory() => getApplicationSupportDirectory();

  @override
  Future<void> setSecret(bool isSecret) async {}
}

class LinuxServices extends _ComputerServices {
  @override
  final AppWindow window = LinuxWindow();

  @override
  DeviceTransport createBluetooth() => BluezTransport();

  @override
  Future<void> openUrl(Uri url) async {
    await Process.run('xdg-open', [url.toString()]);
  }
}

class WindowsServices extends _ComputerServices {
  @override
  AppWindow? get window => null;

  @override
  DeviceTransport createBluetooth() => WindowsTransport();

  @override
  Future<void> openUrl(Uri url) async {
    await Process.run('rundll32', ['url.dll,FileProtocolHandler', '$url']);
  }
}

class MacServices extends _ComputerServices {
  @override
  AppWindow? get window => null;

  @override
  DeviceTransport createBluetooth() => const WindowsTransport(isApple: true);

  @override
  Future<void> openUrl(Uri url) async {
    await Process.run('open', [url.toString()]);
  }
}

class IosServices extends _ComputerServices {
  static const _channel = MethodChannel('dev.gnm.rdbg/platform');

  @override
  AppWindow? get window => null;

  @override
  bool get isPhone => true;

  @override
  bool get offersMcpServer => false;

  @override
  DeviceTransport createBluetooth() => const WindowsTransport(isApple: true);

  @override
  Future<Destination?> pickDestination(String name) async {
    final folder = await getApplicationDocumentsDirectory();
    return _LocalDestination('${folder.path}/$name');
  }

  @override
  Future<void> openAppSettings() => _channel.invokeMethod('openAppSettings');

  @override
  Future<void> openUrl(Uri url) =>
      _channel.invokeMethod('openUrl', url.toString());
}

class _LocalFile implements PickedFile {
  _LocalFile(this._path, this.size);

  final String _path;

  @override
  final int size;

  @override
  String get name => _path.split(Platform.pathSeparator).last;

  @override
  Future<String> open() async => _path;

  @override
  Future<void> close() async {}
}

class _LocalDestination implements Destination {
  _LocalDestination(this.path);

  @override
  final String path;

  @override
  Future<void> finish({required bool success}) async {}
}
