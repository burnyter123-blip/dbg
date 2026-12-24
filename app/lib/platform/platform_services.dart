import 'dart:io';

import 'package:file_selector/file_selector.dart' as selector;
import 'package:path_provider/path_provider.dart';

import '../link/bluez_link.dart';
import '../link/device_link.dart';
import 'android_services.dart';
import 'app_window.dart';

/// Everything that differs between Linux and Android, in one place. File
/// operations fail with `BackendException`.
abstract interface class PlatformServices {
  DeviceTransport createBluetooth();

  /// Null where the app has no window of its own.
  AppWindow? get window;

  /// A touch screen, an on-screen keyboard, and no paths that mean anything to
  /// the operator.
  bool get isPhone;

  /// Whether external MCP clients can use the tools over HTTP.
  bool get offersMcpServer;

  /// A file to copy to the client, or null when the operator cancels.
  Future<PickedFile?> pickFile();

  /// Where to save a file from the client, or null when cancelled.
  Future<Destination?> pickDestination(String name);

  /// A device is connected: keep the app running in the background. Returns
  /// what the operator should know about that, if anything.
  Future<String?> connectionStarted(String device);
  Future<void> connectionEnded();

  /// The operator wants to disconnect, outside the app's window.
  Stream<void> get disconnectRequests;

  /// Where the operator can grant a permission that was denied.
  Future<void> openAppSettings();

  /// Where the app keeps files of its own.
  Future<Directory> dataDirectory();

  /// Whether the window shows something that must not be in a screenshot or in
  /// the list of recent apps.
  Future<void> setSecret(bool isSecret);

  /// Opens a web page in the operator's browser, for signing in to Claude.
  Future<void> openUrl(Uri url);
}

abstract interface class PickedFile {
  String get name;

  /// In bytes, if known.
  int? get size;

  /// Make the file available to the transfer tools under the returned path.
  Future<String> open();

  /// Remove what [open] has made.
  Future<void> close();
}

abstract interface class Destination {
  /// Where the transfer tools write to.
  String get path;

  /// The transfer is over.
  Future<void> finish({required bool success});
}

PlatformServices platformServices() => switch (Platform.operatingSystem) {
  'linux' => LinuxServices(),
  'android' => AndroidServices(),
  final other => throw UnsupportedError('No platform services for $other'),
};

class LinuxServices implements PlatformServices {
  @override
  final AppWindow window = LinuxWindow();

  @override
  DeviceTransport createBluetooth() => BluezTransport();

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

  @override
  Future<void> openUrl(Uri url) async {
    await Process.run('xdg-open', [url.toString()]);
  }
}

class _LocalFile implements PickedFile {
  _LocalFile(this._path, this.size);

  final String _path;

  @override
  final int size;

  @override
  String get name => _path.split('/').last;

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
