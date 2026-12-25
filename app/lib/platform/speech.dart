import 'dart:async';

import 'package:flutter/services.dart';

sealed class SpeechEvent {
  const SpeechEvent();
}

class SpeechHeard extends SpeechEvent {
  const SpeechHeard(this.text, {required this.isFinal});

  final String text;
  final bool isFinal;
}

class SpeechLevel extends SpeechEvent {
  const SpeechLevel(this.level);

  final double level;
}

class SpeechFailed extends SpeechEvent {
  const SpeechFailed(this.message);

  final String message;
}

class SpeechLanguage {
  const SpeechLanguage(this.tag, this.name);

  final String tag;
  final String name;
}

class SpeechLanguages {
  const SpeechLanguages({required this.own, required this.all});

  final List<SpeechLanguage> own;
  final List<SpeechLanguage> all;
}

abstract interface class SpeechInput {
  Future<bool> isAvailable();

  Future<SpeechLanguages> languages();

  Stream<SpeechEvent> listen({String? language});

  Future<void> finish();
}

class AndroidSpeech implements SpeechInput {
  AndroidSpeech() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('dev.gnm.rdbg/speech');

  StreamController<SpeechEvent>? _events;
  int _session = 0;

  Future<void> _onCall(MethodCall call) async {
    final arguments = call.arguments as Map;
    final events = _events;
    if (events == null || arguments['session'] != _session) return;
    switch (call.method) {
      case 'partial':
        events.add(SpeechHeard(arguments['value'] as String, isFinal: false));
      case 'level':
        events.add(SpeechLevel(arguments['value'] as double));
      case 'final':
        events.add(SpeechHeard(arguments['value'] as String, isFinal: true));
        _end(events);
      case 'failed':
        events.add(SpeechFailed(arguments['value'] as String));
        _end(events);
    }
  }

  void _end(StreamController<SpeechEvent> events) {
    if (identical(_events, events)) _events = null;
    unawaited(events.close());
  }

  @override
  Future<bool> isAvailable() async =>
      await _channel.invokeMethod<bool>('isAvailable') ?? false;

  @override
  Future<SpeechLanguages> languages() async {
    final answer = await _channel.invokeMapMethod<String, Object?>('languages');
    List<SpeechLanguage> read(String key) => [
      for (final entry in (answer![key]! as List).cast<Map>())
        SpeechLanguage(entry['tag'] as String, entry['name'] as String),
    ];
    return SpeechLanguages(own: read('own'), all: read('all'));
  }

  @override
  Stream<SpeechEvent> listen({String? language}) {
    final session = ++_session;
    late final StreamController<SpeechEvent> events;
    events = StreamController(
      onListen: () async {
        try {
          await _channel.invokeMethod<void>('start', {
            'session': session,
            'language': language,
          });
        } on PlatformException catch (problem) {
          if (events.isClosed) return;
          events.add(
            SpeechFailed(problem.message ?? 'Speech recognition failed.'),
          );
          _end(events);
        }
      },
      onCancel: () async {
        if (!identical(_events, events)) return;
        _events = null;
        await _channel.invokeMethod<void>('cancel');
      },
    );
    _events = events;
    return events.stream;
  }

  @override
  Future<void> finish() => _channel.invokeMethod<void>('finish');
}
