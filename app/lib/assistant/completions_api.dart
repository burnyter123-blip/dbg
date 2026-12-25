import 'model_api.dart';

/// The Chat Completions API, which most providers and local servers offer in
/// the form that OpenAI gave it.
class CompletionsApi extends ModelApi {
  CompletionsApi({
    required this.address,
    required this.apiKey,
    required super.name,
    required super.model,
    required super.client,
    this.needsReply = false,
    super.retryPause,
  });

  /// Without the last part, as in `https://api.example.com/v1`.
  final Uri address;
  final String? apiKey;

  /// Whether a message of the operator cannot follow the result of a tool, as
  /// it does after a stop.
  final bool needsReply;

  /// Set once the model has refused pictures.
  bool _isBlind = false;

  static const _noPictures =
      'There is a picture here that you cannot see: this model takes none.';

  @override
  String get origin => '$address $model';

  @override
  String get rejected => apiKey == null
      ? '$name wants an API key'
      : '$name did not accept the API key';

  @override
  Future<ApiCall> prepare(ModelRequest request) async => ApiCall(
    address.replace(path: '${address.path}/chat/completions'),
    {if (apiKey case final key?) 'authorization': 'Bearer $key'},
    {
      'model': model,
      'stream': true,
      'messages': _translate(request),
      if (request.tools.isNotEmpty)
        'tools': [
          for (final tool in request.tools)
            {
              'type': 'function',
              'function': {
                'name': tool['name'],
                'description': tool['description'],
                'parameters': tool['input_schema'],
              },
            },
        ],
    },
  );

  List<Map<String, Object?>> _translate(ModelRequest request) {
    final messages = <Map<String, Object?>>[
      {'role': 'system', 'content': request.system},
    ];
    // Providers are strict about the ids of others, so a call that came from
    // elsewhere gets one that all of them take.
    final ids = <String, String>{};
    String idOf(Object? id) =>
        ids[id! as String] ??= 'c${'${ids.length}'.padLeft(8, '0')}';
    for (final message in request.messages) {
      final parts = partsOf(message);
      if (message['role'] == 'assistant') {
        final native = nativeOf(message, this) as Map<String, Object?>?;
        if (native != null) {
          final calls = native['tool_calls'] as List<Object?>? ?? const [];
          final uses = parts.where((part) => part['type'] == 'tool_use');
          for (final (index, use) in uses.indexed) {
            ids[use['id']! as String] = (calls[index]! as Map)['id'] as String;
          }
        }
        messages.add(native ?? _reply(parts, idOf));
      } else {
        messages.addAll(_said(parts, idOf, messages.last));
      }
    }
    return messages;
  }

  static Map<String, Object?> _reply(
    List<Map<String, Object?>> parts,
    String Function(Object?) idOf,
  ) {
    final text = [
      for (final part in parts)
        if (part['type'] == 'text') part['text'],
    ].join('\n\n');
    final calls = [
      for (final part in parts)
        if (part['type'] == 'tool_use')
          {
            'id': idOf(part['id']),
            'type': 'function',
            'function': {
              'name': part['name'],
              'arguments': writeArguments(part['input']),
            },
          },
    ];
    return {
      'role': 'assistant',
      'content': text.isEmpty ? null : text,
      if (calls.isNotEmpty) 'tool_calls': calls,
    };
  }

  /// The results of tools take text only, so their pictures come after them.
  Iterable<Map<String, Object?>> _said(
    List<Map<String, Object?>> parts,
    String Function(Object?) idOf,
    Map<String, Object?> before,
  ) sync* {
    final texts = <String>[];
    final pictures = <Map<String, Object?>>[];
    var isAfterTool = before['role'] == 'tool';
    for (final part in parts) {
      if (part['type'] == 'text') {
        texts.add(part['text']! as String);
        continue;
      }
      final pieces = partsOf(part);
      final images = pieces.where((piece) => piece['type'] == 'image');
      pictures.addAll(images);
      isAfterTool = true;
      yield {
        'role': 'tool',
        'tool_call_id': idOf(part['tool_use_id']),
        'content': [
          for (final piece in pieces)
            if (piece['type'] == 'text') piece['text'],
          if (_isBlind && images.isNotEmpty) _noPictures,
        ].join('\n\n'),
      };
    }
    final shown = _isBlind ? const <Map<String, Object?>>[] : pictures;
    if (texts.isEmpty && shown.isEmpty) return;
    if (needsReply && isAfterTool) {
      yield {'role': 'assistant', 'content': 'I have the result.'};
    }
    yield {
      'role': 'user',
      'content': shown.isEmpty
          ? texts.join('\n\n')
          : [
              {
                'type': 'text',
                'text': texts.isEmpty
                    ? 'The pictures of the tools above.'
                    : texts.join('\n\n'),
              },
              for (final picture in shown)
                {
                  'type': 'image_url',
                  'image_url': {'url': pictureUrl(picture)},
                },
            ],
    };
  }

  @override
  bool adapts(int status, String problem, ModelRequest request) =>
      const {400, 404, 415, 422, 500}.contains(status) &&
      !_isBlind &&
      request.messages.any(_hasPicture) &&
      (_isBlind = true);

  static bool _hasPicture(Map<String, Object?> message) =>
      message['role'] == 'user' &&
      partsOf(message).any(
        (part) =>
            part['type'] == 'tool_result' &&
            partsOf(part).any((piece) => piece['type'] == 'image'),
      );

  @override
  ReplyReader read(ModelRequest request, ReplyListener listener) =>
      _CompletionsReader(name, listener, 'call_${request.messages.length}');
}

class _Call {
  String id = '';
  String name = '';
  final arguments = StringBuffer();

  /// Whatever else belongs to it, such as the signature of Gemini.
  final rest = <String, Object?>{};
}

class _CompletionsReader implements ReplyReader {
  _CompletionsReader(this._name, this._listener, this._idPrefix);

  final String _name;
  final ReplyListener _listener;
  final String _idPrefix;
  final _text = StringBuffer();
  final _calls = <_Call>[];
  final _byIndex = <Object?, _Call>{};

  /// The thoughts, under the name that this provider has for them.
  final _thoughts = <String, StringBuffer>{};
  final _details = <Map<String, Object?>>[];
  String? _ending;

  @override
  void add(Map<String, Object?> event) {
    if (event['error'] case final Object error) {
      throw Retryable(
        '$_name: ${switch (error) {
          {'message': final String text} => text,
          _ => '$error',
        }}',
      );
    }
    if (event case {'choices': [final Map<String, Object?> choice, ...]}) {
      if (choice['delta'] case final Map<String, Object?> delta) _delta(delta);
      _ending = choice['finish_reason'] as String? ?? _ending;
    }
  }

  void _delta(Map<String, Object?> delta) {
    switch (delta['content']) {
      case final String text:
        _say(text);
      case final List<Object?> pieces:
        for (final piece in pieces) {
          if (piece case {'text': final String text}) _say(text);
        }
    }
    if (delta['reasoning_details'] case final List<Object?> pieces) {
      for (final piece in pieces) {
        _addDetail(piece! as Map<String, Object?>);
      }
    }
    for (final name in const ['reasoning_content', 'reasoning']) {
      if (delta[name] case final String text when text.isNotEmpty) {
        (_thoughts[name] ??= StringBuffer()).write(text);
        _listener.progress(text);
        break;
      }
    }
    for (final piece in delta['tool_calls'] as List<Object?>? ?? const []) {
      _addCall(piece! as Map<String, Object?>);
    }
  }

  void _say(String text) {
    if (text.isEmpty) return;
    _text.write(text);
    _listener.text(text);
  }

  void _addCall(Map<String, Object?> piece) {
    final id = piece['id'] as String? ?? '';
    final known = _byIndex[piece['index']];
    // Some number all calls with 0, and only the id tells them apart.
    final isNew =
        known == null || id.isNotEmpty && known.id.isNotEmpty && id != known.id;
    final call = isNew ? _byIndex[piece['index']] = _Call() : known;
    if (isNew) _calls.add(call);
    if (id.isNotEmpty) call.id = id;
    if (piece['function'] case final Map<String, Object?> function) {
      if (function['name'] case final String name when name.isNotEmpty) {
        call.name = name;
      }
      call.arguments.write(switch (function['arguments']) {
        null => '',
        final String text => text,
        final Object arguments => writeArguments(arguments),
      });
    }
    for (final MapEntry(:key, :value) in piece.entries) {
      if (!const {'index', 'id', 'type', 'function'}.contains(key)) {
        call.rest[key] = value;
      }
    }
  }

  /// OpenRouter wants these back in one piece.
  void _addDetail(Map<String, Object?> piece) {
    final last = _details.lastOrNull;
    if (last == null ||
        last['index'] != piece['index'] ||
        last['type'] != piece['type']) {
      _details.add({...piece});
      return;
    }
    for (final MapEntry(:key, :value) in piece.entries) {
      final isText = const {'text', 'summary', 'data'}.contains(key);
      if (isText && value is String) {
        last[key] = '${last[key] ?? ''}$value';
      } else if (value != null) {
        last[key] = value;
      }
    }
  }

  @override
  ModelReply finish() {
    if (_ending == null) throw Retryable('The reply of $_name broke off.');
    final text = _text.toString();
    for (final (index, call) in _calls.indexed) {
      if (call.id.isEmpty) call.id = '${_idPrefix}_$index';
    }
    return ModelReply(
      [
        if (text.trim().isNotEmpty) {'type': 'text', 'text': text},
        for (final (index, call) in _calls.indexed)
          {
            'type': 'tool_use',
            'id': '${_idPrefix}_$index',
            'name': call.name,
            'input': readArguments(call.arguments.toString()),
          },
      ],
      switch (_ending) {
        'length' => 'max_tokens',
        'content_filter' => 'refusal',
        // Not every provider says that it waits for a tool.
        _ => _calls.isEmpty ? 'end_turn' : 'tool_use',
      },
      native: {
        'role': 'assistant',
        'content': text.isEmpty ? null : text,
        if (_details.isNotEmpty)
          'reasoning_details': _details
        else
          for (final MapEntry(:key, :value) in _thoughts.entries)
            key: value.toString(),
        if (_calls.isNotEmpty)
          'tool_calls': [
            for (final call in _calls)
              {
                'id': call.id,
                'type': 'function',
                'function': {
                  'name': call.name,
                  // What cannot be read is not sent back either.
                  'arguments': writeArguments(
                    readArguments(call.arguments.toString()),
                  ),
                },
                ...call.rest,
              },
          ],
      },
    );
  }
}
