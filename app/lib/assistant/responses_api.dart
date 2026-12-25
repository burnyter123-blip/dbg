import 'model_api.dart';

/// The Responses API of OpenAI, with a key or with a ChatGPT plan. Nothing is
/// stored there: every request carries the whole chat.
class ResponsesApi extends ModelApi {
  ResponsesApi({
    required this.token,
    required this.isPlan,
    required super.model,
    required super.client,
    Uri? endpoint,
    super.retryPause,
  }) : endpoint = endpoint ?? Uri.parse('https://api.openai.com/v1/responses'),
       super(name: 'ChatGPT');

  /// The key, or the token of the plan, refreshed first if it has expired.
  final Future<String> Function() token;
  final bool isPlan;
  final Uri endpoint;

  /// Set once the API could not read thoughts from before, for example because
  /// the operator signed in another way.
  bool _dropsThoughts = false;

  /// Older models have no thoughts, and refuse to be asked for them.
  bool get _thinks => isPlan || RegExp(r'^(o\d|gpt-[5-9])').hasMatch(model);

  @override
  String get origin => 'chatgpt/${isPlan ? 'plan' : 'key'}/$model';

  @override
  String get rejected => isPlan
      ? 'The ChatGPT plan was not accepted. Connect it again in the settings'
      : 'The API key was not accepted';

  @override
  Future<ApiCall> prepare(ModelRequest request) async => ApiCall(
    endpoint,
    {'authorization': 'Bearer ${await token()}'},
    {
      'model': model,
      'store': false,
      'stream': true,
      'instructions': request.system,
      'prompt_cache_key': request.chat,
      if (_thinks) 'include': ['reasoning.encrypted_content'],
      // With a key, summaries need an organization that OpenAI has verified.
      if (isPlan) 'reasoning': {'summary': 'auto'},
      'tools': [
        for (final tool in request.tools)
          {
            'type': 'function',
            'name': tool['name'],
            'description': tool['description'],
            'parameters': tool['input_schema'],
            'strict': false,
          },
      ],
      'input': [for (final message in request.messages) ..._translate(message)],
    },
  );

  Iterable<Object?> _translate(Map<String, Object?> message) sync* {
    final isReply = message['role'] == 'assistant';
    if (isReply && !_dropsThoughts) {
      if (nativeOf(message, this) case final List<Object?> items) {
        yield* items;
        return;
      }
    }
    for (final part in partsOf(message)) {
      switch (part['type']) {
        case 'text':
          yield {
            'type': 'message',
            'role': message['role'],
            'content': [
              {
                'type': isReply ? 'output_text' : 'input_text',
                'text': part['text'],
              },
            ],
          };
        case 'tool_use':
          yield {
            'type': 'function_call',
            'call_id': part['id'],
            'name': part['name'],
            'arguments': writeArguments(part['input']),
          };
        case 'tool_result':
          yield {
            'type': 'function_call_output',
            'call_id': part['tool_use_id'],
            'output': [
              for (final piece in partsOf(part))
                piece['type'] == 'image'
                    ? {'type': 'input_image', 'image_url': pictureUrl(piece)}
                    : {'type': 'input_text', 'text': piece['text']},
            ],
          };
      }
    }
  }

  @override
  bool adapts(int status, String problem, ModelRequest request) =>
      status == 400 &&
      !_dropsThoughts &&
      RegExp('encrypted[ _]content').hasMatch(problem) &&
      (_dropsThoughts = true);

  @override
  ReplyReader read(ModelRequest request, ReplyListener listener) =>
      _ResponsesReader(listener);
}

class _ResponsesReader implements ReplyReader {
  _ResponsesReader(this._listener);

  final ReplyListener _listener;
  final _items = <Map<String, Object?>>[];
  String? _stopReason;

  @override
  void add(Map<String, Object?> event) {
    switch (event['type']) {
      case 'response.output_text.delta' || 'response.refusal.delta':
        _listener.text(event['delta']! as String);
      case 'response.reasoning_summary_text.delta':
        _listener.progress(event['delta']! as String);
      case 'response.reasoning_summary_part.done':
        _listener.progress('\n');
      case 'response.output_item.done':
        _items.add(event['item']! as Map<String, Object?>);
      case 'response.completed':
        _stopReason = _calls.isEmpty ? 'end_turn' : 'tool_use';
      case 'response.incomplete':
        _stopReason = switch (event['response']) {
          {'incomplete_details': {'reason': 'content_filter'}} => 'refusal',
          _ => 'max_tokens',
        };
      case 'response.failed':
        throw _problem(switch (event['response']) {
          {'error': final Map<String, Object?> error} => error,
          _ => const {},
        });
      case 'error':
        throw _problem(event);
    }
  }

  static Exception _problem(Map<String, Object?> error) {
    final message = error['message'] as String? ?? 'The request failed.';
    return switch (error['code']) {
      'server_error' || 'rate_limit_exceeded' => Retryable('ChatGPT: $message'),
      'subscription_sharing_usage_limit_exceeded' ||
      'subscription_sharing_usage_unavailable' => AssistantException(
        'Your ChatGPT plan has no usage left for now: $message',
      ),
      _ => AssistantException('ChatGPT: $message'),
    };
  }

  Iterable<Map<String, Object?>> get _calls =>
      _items.where((item) => item['type'] == 'function_call');

  @override
  ModelReply finish() {
    if (_stopReason == null) {
      throw const Retryable('The reply of ChatGPT broke off.');
    }
    return ModelReply(
      [for (final item in _items) ..._read(item)],
      _stopReason,
      // The ids are only known to a server that stores them.
      native: [
        for (final item in _items)
          if (item['type'] != 'reasoning' || item['encrypted_content'] != null)
            {
              for (final MapEntry(:key, :value) in item.entries)
                if (key != 'id' && key != 'status') key: value,
            },
      ],
    );
  }

  static Iterable<Map<String, Object?>> _read(Map<String, Object?> item) sync* {
    switch (item['type']) {
      case 'message':
        for (final part
            in (item['content']! as List).cast<Map<Object?, Object?>>()) {
          final text = (part['text'] ?? part['refusal']) as String? ?? '';
          if (text.trim().isNotEmpty) yield {'type': 'text', 'text': text};
        }
      case 'function_call':
        yield {
          'type': 'tool_use',
          'id': item['call_id'],
          'name': item['name'],
          'input': readArguments(item['arguments']! as String),
        };
    }
  }
}
