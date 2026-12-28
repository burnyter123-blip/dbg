import 'model_api.dart';

const claudeModels = {
  'claude-opus-5-6': 'Claude Opus 5.6',
  'claude-sonnet-5-6': 'Claude Sonnet 5.6',
  'claude-fable-5-2': 'Claude Fable 5.2',
  'claude-haiku-5-5': 'Claude Haiku 5.5',
};

class ClaudeApi extends ModelApi {
  ClaudeApi({
    required this.token,
    required this.isPlan,
    required super.model,
    required super.client,
    Uri? endpoint,
    super.retryPause,
  }) : endpoint =
           endpoint ?? Uri.parse('https://api.anthropic.com/v1/messages'),
       super(name: 'Claude');

  final Future<String> Function() token;
  final bool isPlan;
  final Uri endpoint;

  static const _version = '2026-10-21';
  static const _fallbackBeta = 'server-side-fallback-2026-07-01';
  static const _bindingBeta = 'thinking-binding-controls-2026-08-01';
  static const _planBeta = 'oauth-2025-04-20';
  static const _planIdentity =
      "You are Claude Code, Anthropic's official CLI for Claude.";

  bool _dropsThoughts = false;

  bool get _hasFallback => model != 'claude-haiku-5-5';

  @override
  String get origin => 'claude';

  @override
  String get rejected => isPlan
      ? 'The Claude subscription was not accepted. Reconnect it in the settings'
      : 'The API key was not accepted';

  @override
  Future<ApiCall> prepare(ModelRequest request) async {
    final betas = [
      if (_hasFallback) _fallbackBeta,
      if (_dropsThoughts) _bindingBeta,
      if (isPlan) _planBeta,
    ];
    return ApiCall(
      endpoint,
      {
        if (isPlan)
          'authorization': 'Bearer ${await token()}'
        else
          'x-api-key': await token(),
        'anthropic-version': _version,
        if (betas.isNotEmpty) 'anthropic-beta': betas.join(','),
      },
      {
        'model': model,
        'max_tokens': 64000,
        'stream': true,
        'thinking': {
          'type': 'adaptive',
          'display': 'summarized',
          if (_dropsThoughts)
            'block_binding': {'prefix_mismatch_behavior': 'drop_block'},
        },
        'output_config': {'effort': 'medium'},
        'cache_control': {'type': 'ephemeral'},
        if (_hasFallback) 'fallbacks': 'default',
        'system': isPlan
            ? [
                {'type': 'text', 'text': _planIdentity},
                {'type': 'text', 'text': request.system},
              ]
            : request.system,
        'tools': request.tools,
        'messages': [
          for (final message in request.messages)
            {'role': message['role'], 'content': message['content']},
        ],
      },
    );
  }

  @override
  bool adapts(int status, String problem, ModelRequest request) =>
      status == 400 &&
      !_dropsThoughts &&
      problem.contains('bound to a different conversation') &&
      (_dropsThoughts = true);

  @override
  ReplyReader read(ModelRequest request, ReplyListener listener) =>
      _ClaudeReader(listener);
}

class _ClaudeReader implements ReplyReader {
  _ClaudeReader(this._listener);

  final ReplyListener _listener;
  final _blocks = <int, Map<String, Object?>>{};
  final _inputs = <int, StringBuffer>{};
  String? _stopReason;
  bool _complete = false;

  @override
  void add(Map<String, Object?> event) {
    switch (event['type']) {
      case 'content_block_start':
        final block = Map.of(event['content_block'] as Map<String, Object?>);
        _blocks[event['index'] as int] = block;
        if (block['type'] == 'tool_use') {
          _inputs[event['index'] as int] = StringBuffer();
        }
      case 'content_block_delta':
        _delta(event['index'] as int, event['delta'] as Map<String, Object?>);
      case 'content_block_stop':
        final index = event['index'] as int;
        final input = _inputs[index]?.toString();
        if (input != null && input.isNotEmpty) {
          _blocks[index]!['input'] = readArguments(input);
        }
      case 'message_delta':
        final delta = event['delta'] as Map<String, Object?>;
        _stopReason = delta['stop_reason'] as String? ?? _stopReason;
      case 'message_stop':
        _complete = true;
      case 'error':
        final error = event['error'] as Map<String, Object?>;
        throw Retryable(error['message'] as String? ?? 'The API failed.');
    }
  }

  void _delta(int index, Map<String, Object?> delta) {
    final block = _blocks[index]!;
    void append(String key) =>
        block[key] = '${block[key] ?? ''}${delta[key] as String}';
    switch (delta['type']) {
      case 'text_delta':
        append('text');
        _listener.text(delta['text'] as String);
      case 'thinking_delta':
        append('thinking');
        _listener.progress(delta['thinking'] as String);
      case 'signature_delta':
        append('signature');
      case 'input_json_delta':
        _inputs[index]!.write(delta['partial_json'] as String);
    }
  }

  @override
  ModelReply finish() {
    if (!_complete) {
      throw const Retryable('The reply of the Claude API broke off.');
    }
    final indices = _blocks.keys.toList()..sort();
    return ModelReply([for (final i in indices) _blocks[i]!], _stopReason);
  }
}
