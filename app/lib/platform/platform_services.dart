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

abstract class PlatformServices {
  DeviceTransport createBluetooth();

  AppWindow? get window => null;

  SpeechInput? get speech => null;

  bool get isPhone => false;

  bool get offersMcpServer => true;

  Future<PickedFile?> pickFile() async {
    final file = await selector.openFile();
    if (file == null) return null;
    return _LocalFile(file.path, await File(file.path).length());
  }

  Future<Destination?> pickDestination(String name) async {
    final location = await selector.getSaveLocation(suggestedName: name);
    return location == null ? null : _LocalDestination(location.path);
  }

  Future<String?> connectionStarted(String device) async => null;

  Future<void> connectionEnded() async {}

  Stream<void> get disconnectRequests => const Stream.empty();

  Future<void> openAppSettings() async {}

  Future<Directory> dataDirectory() => getApplicationSupportDirectory();

  Future<void> setSecret(bool isSecret) async {}

  Future<void> openUrl(Uri url);
}

class LinuxServices extends PlatformServices {
  @override
  final AppWindow window = LinuxWindow();

  @override
  DeviceTransport createBluetooth() => BluezTransport();

  @override
  Future<void> openUrl(Uri url) async {
    await Process.run('xdg-open', [url.toString()]);
  }
}

class WindowsServices extends PlatformServices {
  @override
  DeviceTransport createBluetooth() => WindowsTransport();

  @override
  Future<void> openUrl(Uri url) async {
    await Process.run('rundll32', ['url.dll,FileProtocolHandler', '$url']);
  }
}

class MacServices extends PlatformServices {
  @override
  DeviceTransport createBluetooth() => const WindowsTransport(isApple: true);

  @override
  Future<void> openUrl(Uri url) async {
    await Process.run('open', [url.toString()]);
  }
}

class IosServices extends PlatformServices {
  static const _channel = MethodChannel('dev.gnm.rdbg/platform');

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
