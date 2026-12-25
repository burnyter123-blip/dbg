import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/backend.dart';
import '../link/android_link.dart';
import '../link/device_link.dart';
import 'app_window.dart';
import 'platform_services.dart';
import 'speech.dart';

class AndroidServices implements PlatformServices {
  AndroidServices() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'disconnect') _disconnects.add(null);
    });
  }

  static const _channel = MethodChannel('dev.gnm.rdbg/platform');
  final _disconnects = StreamController<void>.broadcast();

  @override
  DeviceTransport createBluetooth() => AndroidTransport();

  @override
  AppWindow? get window => null;

  @override
  final SpeechInput speech = AndroidSpeech();

  @override
  bool get isPhone => true;

  @override
  bool get offersMcpServer => false;

  @override
  Future<PickedFile?> pickFile() async {
    final file = await _call<Map<Object?, Object?>?>('pickFile');
    return file == null ? null : _Document(file);
  }

  @override
  Future<Destination?> pickDestination(String name) async {
    final file = await _call<Map<Object?, Object?>?>('pickDestination', name);
    return file == null ? null : _NewDocument(file);
  }

  @override
  Future<String?> connectionStarted(String device) async =>
      switch (await _call<String>('connectionStarted', device)) {
        'hidden' =>
          'Notifications are turned off for rdbg, so Android does not show '
              'that it is connected while you use another app.',
        'unprotected' =>
          'Without the permission "Nearby devices", Android can end this '
              'connection while you use another app.',
        _ => null,
      };

  @override
  Future<void> connectionEnded() => _call('connectionEnded');

  @override
  Stream<void> get disconnectRequests => _disconnects.stream;

  @override
  Future<void> openAppSettings() => _call('openAppSettings');

  @override
  Future<Directory> dataDirectory() => getApplicationSupportDirectory();

  @override
  Future<void> setSecret(bool isSecret) => _call('setSecret', isSecret);

  @override
  Future<void> openUrl(Uri url) => _call('openUrl', url.toString());
}

Future<T> _call<T>(String method, [Object? arguments]) async {
  try {
    return await AndroidServices._channel.invokeMethod<T>(method, arguments)
        as T;
  } on PlatformException catch (problem) {
    throw BackendException(
      'Android could not open the file: ${problem.message ?? problem.code}',
    );
  }
}

class _Document implements PickedFile {
  _Document(Map<Object?, Object?> json)
    : _uri = json['uri'] as String,
      name = json['name'] as String,
      size = json['size'] as int?;

  final String _uri;
  String? _copy;

  @override
  final String name;
  @override
  final int? size;

  @override
  Future<String> open() async =>
      _copy = await _call<String>('copyIn', {'uri': _uri, 'name': name});

  @override
  Future<void> close() async {
    if (_copy case final copy?) await _call<void>('deleteCopy', copy);
  }
}

class _NewDocument implements Destination {
  _NewDocument(Map<Object?, Object?> json)
    : _uri = json['uri'] as String,
      path = json['path'] as String;

  final String _uri;

  @override
  final String path;

  @override
  Future<void> finish({required bool success}) async {
    try {
      if (success) {
        await _call<void>('copyOut', {'uri': _uri, 'path': path});
      } else {
        await _call<void>('deleteDocument', {'uri': _uri});
      }
    } finally {
      await _call<void>('deleteCopy', path);
    }
  }
}
