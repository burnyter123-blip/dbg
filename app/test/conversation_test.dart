import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rdbg_app/assistant/claude_api.dart';
import 'package:rdbg_app/assistant/conversation.dart';
import 'package:rdbg_app/assistant/model_api.dart';
import 'package:rdbg_app/core/backend.dart';

import 'support/fake_backend.dart';
import 'support/mock_claude.dart';

Map<String, Object?> text(String text) => {'type': 'text', 'text': text};
Map<String, Object?> command(String id, String command) => {
  'type': 'tool_use',
  'id': id,
  'name': 'run_command',
  'input': {'command': command},
};
const thinking = {
  'type': 'thinking',
  'thinking': 'Looking at the network',
  'signature': 'signed',
};
const emptyThinking = {
  'type': 'thinking',
  'thinking': '',
  'signature': 'signed too',
};

void main() {
  late MockClaude claude;
  late FakeBackend backend;
  late Conversation conversation;
  late http.Client client;

  setUp(() async {
    claude = await MockClaude.start();
    backend = FakeBackend({
      'call_tool': (params) => 'ran ${(params['arguments'] as Map)['command']}',
    });
    conversation = Conversation(backend);
    client = http.Client();
    addTearDown(client.close);
  });
  tearDown(() => claude.close());

  ModelApi api([String model = 'claude-opus-5-6']) => ClaudeApi(
    model: model,
    auth: const ApiKeyAuth('test-key'),
    client: client,
    endpoint: claude.uri,
    retryPause: const Duration(milliseconds: 1),
  );

  Future<void> say(String text, [String model = 'claude-opus-5-6']) =>
      conversation.say(text, api(model));

  List<Notice> notices() => conversation.items.whereType<Notice>().toList();

  test('runs tools until the model is done', () async {
    claude
      ..replyWith([
        thinking,
        text('I check.'),
        command('a', 'ip a'),
        command('b', 'ip r'),
      ], 'tool_use')
      ..replyWith([emptyThinking, text('All good.')], 'end_turn');
    await say('Check the network');

    expect(conversation.isRunning, false);
    expect(claude.bodies.first['model'], 'claude-opus-5-6');
    expect(claude.bodies.first['fallbacks'], 'default');
    expect(claude.bodies.first['tools'], [
      {
        'name': 'run_command',
        'description': 'Run a command.',
        'input_schema': backend.tools.single['inputSchema'],
      },
    ]);
    expect(claude.headers.first, {
      'x-api-key': 'test-key',
      'authorization': null,
      'anthropic-version': '2026-10-21',
      'anthropic-beta': 'server-side-fallback-2026-07-01',
    });
    expect(claude.bodies.last['messages'], [
      {'role': 'user', 'content': 'Check the network'},
      {
        'role': 'assistant',
        'content': [
          thinking,
          text('I check.'),
          command('a', 'ip a'),
          command('b', 'ip r'),
        ],
      },
      {
        'role': 'user',
        'content': [
          {'type': 'tool_result', 'tool_use_id': 'a', 'content': 'ran ip a'},
          {'type': 'tool_result', 'tool_use_id': 'b', 'content': 'ran ip r'},
        ],
      },
    ]);
    expect(conversation.messages.last['content'], [
      emptyThinking,
      text('All good.'),
    ]);
    expect(
      [for (final (_, params) in backend.requests) params['source']],
      ['assistant', 'assistant'],
    );
  });

  test('a failed tool is reported to the model', () async {
    backend.answers['call_tool'] = (_) =>
        throw const BackendException('no agent');
    claude
      ..replyWith([command('a', 'ls')], 'tool_use')
      ..replyWith([text('No agent.')], 'end_turn');
    await say('List');
    expect((claude.bodies.last['messages'] as List).last, {
      'role': 'user',
      'content': [
        {
          'type': 'tool_result',
          'tool_use_id': 'a',
          'content': 'no agent',
          'is_error': true,
        },
      ],
    });
  });

  group('pictures', () {
    Object answer(String data) => {
      'text': 'Monitor 1',
      'images': [
        {'media_type': 'image/png', 'data': data},
      ],
    };
    Map<String, Object?> image(String data) => {
      'type': 'image',
      'source': {'type': 'base64', 'media_type': 'image/png', 'data': data},
    };
    Object? lastResult() =>
        ((claude.bodies.last['messages'] as List).last['content'] as List)
            .last['content'];

    test('of a tool go to the model and into the chat', () async {
      backend.answers['call_tool'] = (_) => answer(onePixel);
      claude
        ..replyWith([command('a', 'x')], 'tool_use')
        ..replyWith([text('I see.')], 'end_turn');
      await say('Look');
      expect(lastResult(), [text('Monitor 1'), image(onePixel)]);
      final use = conversation.items.whereType<ToolUse>().single;
      expect(use.result, 'Monitor 1');
      expect(use.pictures.single.bytes, hasLength(greaterThan(60)));
    });

    test('that no longer fit are left out, and both sides know', () async {
      final large = 'A' * (Conversation.maxPicturesLength ~/ 2 - 4);
      final answers = [large, onePixel, large, onePixel];
      backend.answers['call_tool'] = (_) => answer(answers.removeAt(0));
      claude.replyWith([
        for (final id in ['a', 'b', 'c', 'd']) command(id, id),
      ], 'tool_use');
      claude.replyWith([text('Fine.')], 'end_turn');
      await say('Look');
      final results =
          (claude.bodies.last['messages'] as List).last['content'] as List;
      final pictures = [
        for (final result in results)
          (result['content'] as List).where((b) => b['type'] == 'image').length,
      ];
      expect(pictures, [1, 1, 0, 1]);
      expect(
        ((results[2]['content'] as List).single as Map)['text'],
        allOf(startsWith('Monitor 1'), contains('not included')),
      );
      expect(notices().single.text, contains('new chat'));
      final before = claude.bodies.last['messages'] as List;
      claude.replyWith([text('Yes.')], 'end_turn');
      await say('Still there?');
      expect(
        (claude.bodies.last['messages'] as List).take(before.length),
        before,
      );
    });

    test('are not taken once access has been turned off', () async {
      var isAllowed = true;
      conversation = Conversation(backend, mayUse: (_) => isAllowed);
      backend.answers['call_tool'] = (_) {
        isAllowed = false;
        return answer(onePixel);
      };
      claude
        ..replyWith([command('a', 'x'), command('b', 'y')], 'tool_use')
        ..replyWith([text('Fine.')], 'end_turn');
      await say('Look');
      expect(backend.requests, hasLength(1));
      expect(lastResult(), contains('turned off'));
    });
  });

  test('stop ends a running tool and the ones after it', () async {
    final started = Completer<void>();
    backend.answers['call_tool'] = (_) {
      started.complete();
      return Completer<Object?>().future;
    };
    claude.replyWith([command('a', 'sleep'), command('b', 'x')], 'tool_use');
    final done = say('Wait');
    await started.future;
    conversation.stop();
    await done;

    expect(
      [for (final (method, _) in backend.requests) method],
      ['call_tool', 'release_mouse'],
    );
    expect(claude.bodies, hasLength(1));
    expect(
      [for (final use in conversation.items.whereType<ToolUse>()) use.state],
      [ToolState.stopped, ToolState.stopped],
    );
    expect(conversation.messages, hasLength(3));

    claude.replyWith([text('Fine.')], 'end_turn');
    await say('Go on');
    expect(claude.bodies.last['messages'], hasLength(4));
    expect(conversation.isRunning, false);
  });

  test('stop ends a reply that is being written', () async {
    claude.replyWith([text('Never finished')], 'end_turn', hang: true);
    final done = say('Hello');
    while (conversation.items.whereType<AssistantText>().isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    conversation.stop();
    await done;
    expect(conversation.messages, hasLength(1));
    expect(notices().single.text, 'Stopped.');
    expect(conversation.canRetry, true);
    claude.replyWith([text('Hi')], 'end_turn');
    await conversation.retry(api());
    expect(claude.bodies.last['messages'], hasLength(1));
    expect(conversation.canRetry, false);
  });

  test('tools of a reply that was cut off do not run', () async {
    claude.replyWith([command('a', 'rm half')], 'max_tokens');
    await say('Go');
    expect(backend.requests, isEmpty);
    expect(
      conversation.items.whereType<ToolUse>().single.state,
      ToolState.failed,
    );
  });

  test('a declined reply is discarded', () async {
    claude.replyWith([text('Partial'), command('a', 'x')], 'refusal');
    await say('Go');
    expect(backend.requests, isEmpty);
    expect(conversation.items.whereType<AssistantText>(), isEmpty);
    expect(conversation.messages, hasLength(1));
  });

  test('after a fallback only text from before it is kept', () async {
    const marker = {
      'type': 'fallback',
      'from': {'model': 'claude-opus-5-6'},
      'to': {'model': 'claude-opus-4-8'},
    };
    claude
      ..replyWith([
        thinking,
        text('Before'),
        command('lost', 'x'),
        marker,
        command('kept', 'y'),
      ], 'tool_use')
      ..replyWith([text('Done')], 'end_turn');
    await say('Go');
    expect(conversation.messages[1]['content'], [
      text('Before'),
      marker,
      command('kept', 'y'),
    ]);
    expect(backend.requests, hasLength(1));
  });

  test('busy servers and broken replies are tried again', () async {
    claude
      ..failWith(529)
      ..failWith(429, headers: {'retry-after': '0'})
      ..replyWith([text('Half')], 'end_turn', breakOff: true)
      ..replyWith([text('Whole')], 'end_turn');
    await say('Hello');
    expect(claude.bodies, hasLength(4));
    expect(
      [
        for (final item in conversation.items.whereType<AssistantText>())
          item.text,
      ],
      ['Whole'],
    );
  });

  test('a wrong key is not tried again and never shown', () async {
    claude.failWith(401);
    await say('Hello');
    expect(claude.bodies, hasLength(1));
    expect(notices().single.text, contains('not accepted'));
    expect(notices().single.text, isNot(contains('test-key')));
  });

  test('Haiku is used without fallback', () async {
    claude.replyWith([text('Hi')], 'end_turn');
    await say('Hello', 'claude-haiku-5-5');
    expect(claude.bodies.single.containsKey('fallbacks'), false);
    expect(claude.headers.single['anthropic-beta'], isNull);
  });

  test(
    'thoughts from before a change are dropped when Claude says so',
    () async {
      claude
        ..replies.add((response) async {
          response.statusCode = 400;
          response.write(
            '{"error": {"message": "messages.1.content.0: `thinking` block is '
            'bound to a different conversation"}}',
          );
          await response.close();
        })
        ..replyWith([text('Fine.')], 'end_turn');
      await say('Hello');
      expect(notices(), isEmpty);
      expect(claude.bodies.last['thinking'], {
        'type': 'adaptive',
        'display': 'summarized',
        'block_binding': {'prefix_mismatch_behavior': 'drop_block'},
      });
      expect(
        claude.headers.last['anthropic-beta'],
        contains('thinking-binding-controls-2026-08-01'),
      );
    },
  );
}
