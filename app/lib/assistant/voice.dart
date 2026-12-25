import 'dart:async';

import 'package:flutter/foundation.dart';

import '../platform/speech.dart';

enum VoicePhase { idle, listening, sending }

class VoiceInput extends ChangeNotifier {
  VoiceInput(
    this._speech, {
    required this.onSay,
    required this.onEdit,
    this.grace = const Duration(seconds: 2),
  });

  final SpeechInput _speech;

  final void Function(String text) onSay;

  final void Function(String text) onEdit;

  final Duration grace;

  VoicePhase phase = VoicePhase.idle;
  String text = '';
  double level = 0;
  String? problem;

  StreamSubscription<SpeechEvent>? _listening;
  Timer? _sending;

  bool get isActive => phase != VoicePhase.idle;

  void start({String? language}) {
    _stop();
    phase = VoicePhase.listening;
    text = '';
    level = 0;
    problem = null;
    _listening = _speech.listen(language: language).listen(_onEvent);
    notifyListeners();
  }

  void _onEvent(SpeechEvent event) {
    switch (event) {
      case SpeechLevel(:final level):
        this.level = level;
      case SpeechHeard(:final text, isFinal: false):
        this.text = text;
      case SpeechHeard(text: final heard, isFinal: true):
        _heardAll(heard.trim().isEmpty ? text : heard);
      case SpeechFailed(:final message):
        final heard = text;
        _stop();
        problem = message;
        if (heard.trim().isNotEmpty) onEdit(heard.trim());
    }
    notifyListeners();
  }

  void _heardAll(String heard) {
    _stop();
    if (heard.trim().isEmpty) {
      problem = 'Nothing was heard.';
      return;
    }
    text = heard.trim();
    phase = VoicePhase.sending;
    _sending = Timer(grace, sayNow);
  }

  void finish() {
    if (phase == VoicePhase.listening) unawaited(_speech.finish());
  }

  void sayNow() {
    if (phase != VoicePhase.sending) return finish();
    final heard = text;
    _stop();
    notifyListeners();
    onSay(heard);
  }

  void edit() {
    final heard = text.trim();
    _stop();
    notifyListeners();
    if (heard.isNotEmpty) onEdit(heard);
  }

  void cancel() {
    _stop();
    notifyListeners();
  }

  void _stop() {
    unawaited(_listening?.cancel());
    _listening = null;
    _sending?.cancel();
    _sending = null;
    phase = VoicePhase.idle;
    text = '';
    level = 0;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}
