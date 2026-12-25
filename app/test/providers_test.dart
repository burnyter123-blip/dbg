import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rdbg_app/assistant/chat_store.dart';
import 'package:rdbg_app/assistant/chatgpt_login.dart';
import 'package:rdbg_app/assistant/claude_api.dart';
import 'package:rdbg_app/assistant/completions_api.dart';
import 'package:rdbg_app/assistant/conversation.dart';
import 'package:rdbg_app/assistant/model_api.dart';
import 'package:rdbg_app/assistant/plan.dart';
import 'package:rdbg_app/assistant/providers.dart';
import 'package:rdbg_app/assistant/responses_api.dart';
import 'package:rdbg_app/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_backend.dart';
import 'support/mock_api.dart';
import 'support/mock_claude.dart';

Map<String, Object?> piece(Map<String, Object?> delta, [String? ending]) => {
  'choices': [
    {'delta': delta, 'finish_reason': ending},
  ],
};

Map<String, Object?> call(String id, String arguments, {int index = 0}) => {
  'index': index,
  'id': id,
  'type': 'function',
  'function': {'name': 'run_command', 'arguments': arguments},
};

void main() {
  late MockApi server;
  late http.Client client;
  late FakeBackend backend;
  late Conversation chat;

  setUp(() async {
    server = await MockApi.start();
    client = http.Client();
    backend = FakeBackend({
      'call_tool': (params) => 'ran ${(params['arguments'] as Map)['command']}',
    });
    chat = Conversation(backend);
  });
  tearDown(() async {
    client.close();
    await server.close();
  });

  CompletionsApi completions({
    String model = 'small',
    bool needsReply = false,
  }) => CompletionsApi(
    name: 'Test',
    address: server.at('/v1'),
    apiKey: 'key',
    model: model,
    client: client,
    needsReply: needsReply,
    retryPause: const Duration(milliseconds: 1),
  );

  ResponsesApi responses({bool isPlan = true}) => ResponsesApi(
    token: () async => 'token',
    isPlan: isPlan,
    model: 'gpt-6',
    client: client,
    endpoint: server.at('/v1/responses'),
    retryPause: const Duration(milliseconds: 1),
  );

  List<Map<String, Object?>> sent([int? index]) =>
      (((index == null ? server.bodies.last : server.bodies[index])!
                  as Map)['messages']
              as List)
          .cast();
  List<ToolUse> uses() => chat.items.whereType<ToolUse>().toList();
  String said() =>
      chat.items.whereType<AssistantText>().map((item) => item.text).join('|');

  group('Chat Completions', () {
    test('runs tools and sends back what only this model can read', () async {
      server.answers
        ..add((
          200,
          [
            piece({'role': 'assistant', 'reasoning_content': 'Hm, '}),
            piece({'reasoning_content': 'the network.'}),
            piece({'content': 'I '}),
            piece({'content': 'check.'}),
            piece({
              'tool_calls': [
                {
                  ...call('functions.run:0', '{"comm'),
                  'extra_content': {
                    'google': {'thought_signature': 'signed'},
                  },
                },
              ],
            }),
            piece({
              'tool_calls': [
                {
                  'index': 0,
                  'function': {'arguments': 'and":"ip a"}'},
                },
              ],
            }),
            piece({}, 'tool_calls'),
          ],
        ))
        ..add((
          200,
          [
            piece({'content': 'Good.'}, 'stop'),
          ],
        ));
      await chat.say('Check', completions());

      expect(server.requests.first, (
        'POST /v1/chat/completions',
        'Bearer key',
      ));
      final first = server.bodies.first! as Map;
      expect(first['tools'], [
        {
          'type': 'function',
          'function': {
            'name': 'run_command',
            'description': 'Run a command.',
            'parameters': backend.tools.single['inputSchema'],
          },
        },
      ]);
      expect(
        [for (final m in sent()) m['role']],
        ['system', 'user', 'assistant', 'tool'],
      );
      expect(sent()[2], {
        'role': 'assistant',
        'content': 'I check.',
        'reasoning_content': 'Hm, the network.',
        'tool_calls': [
          {
            'id': 'functions.run:0',
            'type': 'function',
            'function': {
              'name': 'run_command',
              'arguments': '{"command":"ip a"}',
            },
            'extra_content': {
              'google': {'thought_signature': 'signed'},
            },
          },
        ],
      });
      expect(sent()[3], {
        'role': 'tool',
        'tool_call_id': 'functions.run:0',
        'content': 'ran ip a',
      });
      expect(said(), 'I check.|Good.');
      expect(
        chat.items.whereType<AssistantProgress>().single.text,
        'Hm, the network.',
      );
    });

    test('tells calls apart that all have the same number', () async {
      server.answers
        ..add((
          200,
          [
            piece({
              'tool_calls': [call('a', '{"command":"one"}')],
            }),
            piece({
              'tool_calls': [call('b', '{"command":"two"}')],
            }, 'stop'),
          ],
        ))
        ..add((
          200,
          [
            piece({'content': 'Done'}, 'stop'),
          ],
        ));
      await chat.say('Go', completions());
      expect([for (final use in uses()) use.result], ['ran one', 'ran two']);
    });

    test('another model gets a chat that it can read', () async {
      server.answers
        ..add((
          200,
          [
            piece({
              'reasoning': 'Secret',
              'tool_calls': [call('a', '{"command":"one"}')],
            }, 'tool_calls'),
          ],
        ))
        ..add((
          200,
          [
            piece({'content': 'Done'}, 'stop'),
          ],
        ))
        ..add((
          200,
          [
            piece({'content': 'Yes'}, 'stop'),
          ],
        ));
      await chat.say('Go', completions());
      await chat.say('Sure?', completions(model: 'other'));
      expect(sent()[2], {
        'role': 'assistant',
        'content': null,
        'tool_calls': [
          {
            'id': 'c00000000',
            'type': 'function',
            'function': {
              'name': 'run_command',
              'arguments': '{"command":"one"}',
            },
          },
        ],
      });
      expect(sent()[3]['tool_call_id'], 'c00000000');

      // And Claude gets nothing that is not its own.
      final claude = await MockClaude.start();
      addTearDown(claude.close);
      claude.replyWith([
        {'type': 'text', 'text': 'Hi'},
      ], 'end_turn');
      await chat.say(
        'And you?',
        ClaudeApi(
          auth: const ApiKeyAuth('key'),
          model: 'claude-opus-5-6',
          client: client,
          endpoint: claude.uri,
        ),
      );
      final messages = claude.bodies.single['messages']! as List;
      expect((messages[1] as Map).keys, ['role', 'content']);
      final use = ((messages[1] as Map)['content'] as List).single as Map;
      expect(use['id'], matches(r'^[a-zA-Z0-9_-]+$'));
      expect(jsonEncode(messages), isNot(contains('Secret')));
    });

    test('goes on without pictures if the model takes none', () async {
      backend.answers['call_tool'] = (_) => {
        'text': 'Monitor 1',
        'images': [
          {'media_type': 'image/png', 'data': onePixel},
        ],
      };
      server.answers
        ..add((
          200,
          [
            piece({
              'tool_calls': [call('a', '{}')],
            }, 'tool_calls'),
          ],
        ))
        ..add((400, {'error': 'no vision'}))
        ..add((
          200,
          [
            piece({'content': 'I cannot see it'}, 'stop'),
          ],
        ));
      await chat.say('Look', completions(needsReply: true));
      expect(sent(1).last['role'], 'user');
      expect(sent(1)[4]['role'], 'assistant');
      expect(jsonEncode(sent(1)), contains('data:image/png;base64,$onePixel'));
      expect(jsonEncode(sent()), isNot(contains(onePixel)));
      expect(sent().last['content'], contains('takes none'));
      expect(chat.items.whereType<Notice>(), isEmpty);
    });

    test('a problem is told in the words of the server', () async {
      server.answers.add((
        404,
        [
          {
            'error': {'message': 'no such model'},
          },
        ],
      ));
      // The list is an error of Gemini, not a stream.
      await chat.say('Hi', completions());
      expect(chat.items.last, isA<Notice>());
      expect(chat.canRetry, true);
    });
  });

  group('Responses', () {
    const reasoning = {
      'type': 'reasoning',
      'id': 'rs_1',
      'summary': <Object?>[],
      'encrypted_content': 'sealed',
    };
    Map<String, Object?> done(Map<String, Object?> item) => {
      'type': 'response.output_item.done',
      'item': item,
    };
    Map<String, Object?> message(String text) => {
      'type': 'message',
      'id': 'msg_1',
      'status': 'completed',
      'role': 'assistant',
      'content': [
        {'type': 'output_text', 'text': text},
      ],
    };
    const completed = {
      'type': 'response.completed',
      'response': <String, Object?>{},
    };

    test('runs tools and keeps its sealed thoughts', () async {
      server.answers
        ..add((
          200,
          [
            {
              'type': 'response.reasoning_summary_text.delta',
              'delta': 'Looking',
            },
            done(reasoning),
            done({
              'type': 'function_call',
              'id': 'fc_1',
              'status': 'completed',
              'call_id': 'call_1',
              'name': 'run_command',
              'arguments': '{"command":"ip a"}',
            }),
            completed,
          ],
        ))
        ..add((
          200,
          [
            {'type': 'response.output_text.delta', 'delta': 'Good.'},
            done(message('Good.')),
            completed,
          ],
        ));
      await chat.say('Check', responses());
      final body = server.bodies.last! as Map;
      expect(body['store'], false);
      expect(body['stream'], true);
      expect(body['include'], ['reasoning.encrypted_content']);
      expect(body.containsKey('max_output_tokens'), false);
      expect(body['input'], [
        {
          'type': 'message',
          'role': 'user',
          'content': [
            {'type': 'input_text', 'text': 'Check'},
          ],
        },
        {
          'type': 'reasoning',
          'summary': <Object?>[],
          'encrypted_content': 'sealed',
        },
        {
          'type': 'function_call',
          'call_id': 'call_1',
          'name': 'run_command',
          'arguments': '{"command":"ip a"}',
        },
        {
          'type': 'function_call_output',
          'call_id': 'call_1',
          'output': [
            {'type': 'input_text', 'text': 'ran ip a'},
          ],
        },
      ]);
      expect(said(), 'Good.');
    });

    test('drops thoughts that a new sign-in cannot read', () async {
      server.answers
        ..add((200, [done(reasoning), done(message('One')), completed]))
        ..add((
          400,
          {
            'error': {
              'message': 'The encrypted content could not be verified.',
            },
          },
        ))
        ..add((200, [done(message('Two')), completed]));
      await chat.say('Hi', responses());
      await chat.say('Again', responses());
      expect(jsonEncode(server.bodies[1]), contains('sealed'));
      expect(jsonEncode(server.bodies[2]), isNot(contains('sealed')));
      expect(chat.items.whereType<Notice>(), isEmpty);
    });

    test('a used up plan is told and not tried again', () async {
      server.answers.add((
        200,
        [
          {
            'type': 'response.failed',
            'response': {
              'error': {
                'code': 'subscription_sharing_usage_limit_exceeded',
                'message': 'Wait an hour.',
              },
            },
          },
        ],
      ));
      await chat.say('Hi', responses());
      expect(server.bodies, hasLength(1));
      expect(
        (chat.items.last as Notice).text,
        'Your ChatGPT plan has no usage left for now: Wait an hour.',
      );
    });
  });

  group('signing in with ChatGPT', () {
    test('comes back through the browser with a client of its own', () async {
      final login = ChatGptLogin(
        client,
        host: 'urn:uuid:1',
        server: server.at(''),
      );
      final signIn = await login.start();
      addTearDown(signIn.close);
      final asked = signIn.url.queryParameters;
      expect(asked['client_id'], 'dynamic_agent_client');
      expect(asked['ext_agent_host_id'], 'urn:uuid:1');
      final redirect = Uri.parse(asked['redirect_uri']!);
      expect(redirect.host, '127.0.0.1');
      expect(redirect.path, '/auth/callback');

      final wrong = await client.get(
        redirect.replace(queryParameters: {'code': 'x', 'state': 'guessed'}),
      );
      expect(wrong.statusCode, 404);
      await client.get(
        redirect.replace(
          queryParameters: {
            'code': 'the-code',
            'state': asked['state'],
            'client_id': 'oaiapp_1',
          },
        ),
      );
      server.answers.add((
        200,
        {
          'access_token': 'access',
          'refresh_token': 'refresh',
          'expires_in': 3600,
          'scope': 'openid chatgpt.tokens.use.direct',
        },
      ));
      final tokens = await signIn.complete(await signIn.arrival);
      expect((tokens.access, tokens.client), ('access', 'oaiapp_1'));
      final traded = server.bodies.single! as Map;
      expect(traded['client_id'], 'oaiapp_1');
      expect(traded['redirect_uri'], '$redirect');
      expect(
        challengeOf(traded['code_verifier']! as String),
        asked['code_challenge'],
      );

      server.answers.add((200, {'access_token': 'new', 'expires_in': 3600}));
      final renewed = await login.refresh(tokens);
      expect(
        (renewed.access, renewed.refresh, renewed.client),
        ('new', 'refresh', 'oaiapp_1'),
      );
    });

    test('needs the right to use the plan', () async {
      final signIn = await ChatGptLogin(
        client,
        host: 'h',
        server: server.at(''),
      ).start();
      addTearDown(signIn.close);
      final state = signIn.url.queryParameters['state'];
      await expectLater(
        signIn.complete('http://127.0.0.1/?code=x&client_id=y&state=other'),
        throwsA(isA<AssistantException>()),
      );
      server.answers.add((
        200,
        {'access_token': 'a', 'refresh_token': 'r', 'scope': 'openid'},
      ));
      await expectLater(
        signIn.complete('http://127.0.0.1/?code=x&client_id=y&state=$state'),
        throwsA(
          isA<AssistantException>().having(
            (problem) => problem.message,
            'message',
            contains('did not allow'),
          ),
        ),
      );
    });
  });

  group('settings', () {
    late Settings settings;
    late MemorySecretStore secrets;

    setUp(() async {
      SharedPreferences.setMockInitialValues({'model': 'claude-sonnet-5-6'});
      secrets = MemorySecretStore()..values['anthropic_api_key'] = 'old key';
      settings = await Settings.load(secrets);
    });

    test('keep the key and model of before', () {
      expect(settings.isAssistantReady, true);
      expect(settings.provider, Provider.claude);
      expect(settings.keyOf(Provider.claude), 'old key');
      expect(settings.modelOf(Provider.claude)!.id, 'claude-sonnet-5-6');
    });

    test('a server is stored only if it answers', () async {
      final providers = Providers(settings, client);
      final address = completeAddress('127.0.0.1:${server.at('').port}/')!;
      expect(address.path, '/v1');
      server.answers.add((401, {'error': 'who are you'}));
      await expectLater(
        providers.connectKey(Provider.compatible, 'bad', address: address),
        throwsA(isA<AssistantException>()),
      );
      expect(settings.isConnected(Provider.compatible), false);
      expect(secrets.values.containsKey('compatible_key'), false);

      server.answers.add((
        200,
        {
          'data': [
            {'id': 'qwen'},
            {'id': 'nomic-embed-text'},
            {'id': 'Llama'},
          ],
        },
      ));
      await providers.connectKey(Provider.compatible, 'good', address: address);
      expect(server.requests.last, ('GET /v1/models', 'Bearer good'));
      expect(
        [for (final m in settings.modelsOf(Provider.compatible)) m.id],
        ['Llama', 'qwen'],
      );
      settings.choose(Provider.compatible, 'qwen');
      expect(providers.current(), isA<CompletionsApi>());
      expect((await Settings.load(secrets)).provider, Provider.compatible);

      await providers.disconnect(Provider.compatible);
      expect(settings.provider, Provider.claude);
      expect(secrets.values.containsKey('compatible_key'), false);
    });

    test('models are read from every kind of list', () {
      List<String> names(Object json) => [
        for (final model in readModels(jsonEncode(json))) model.name,
      ];
      expect(
        names({
          'models': [
            {'slug': 'a', 'display_name': 'Model A', 'visibility': 'list'},
            {'slug': 'b', 'display_name': 'Model B', 'visibility': 'hide'},
          ],
        }),
        ['Model A'],
      );
      expect(
        names({
          'data': [
            {'id': 'models/gemini-3'},
          ],
        }),
        ['gemini-3'],
      );
      expect(() => readModels('<html>'), throwsA(isA<AssistantException>()));
    });
  });

  group('stored chats', () {
    late Directory folder;
    late ChatStore store;

    setUp(() async {
      folder = Directory.systemTemp.createTempSync('rdbg-chats-');
      store = ChatStore();
      await store.load(folder);
      chat = Conversation(backend, onChanged: store.save);
    });
    tearDown(() => folder.deleteSync(recursive: true));

    Future<Conversation> reopen() async {
      final other = ChatStore();
      await other.load(folder);
      final summary = other.chats.single;
      return Conversation.restore(
        backend,
        summary,
        await other.read(summary.id),
        mayUse: (_) => true,
      );
    }

    test('go on after a restart, on another PC', () async {
      backend.answers['call_tool'] = (_) => {
        'text': 'Monitor 1',
        'images': [
          {'media_type': 'image/png', 'data': onePixel},
        ],
      };
      server.answers
        ..add((
          200,
          [
            piece({'reasoning': 'Hm'}),
            piece({
              'content': 'I look.',
              'tool_calls': [call('a', '{"command":"x"}')],
            }, 'tool_calls'),
          ],
        ))
        ..add((400, {'error': 'broken'}))
        ..add((400, {'error': 'broken'}));
      const question = 'Why does the printer at the front desk not print?';
      await chat.say(question, completions(), client: 'FRONT-DESK');
      await store.settled;
      expect(store.problem, null);

      final opened = await reopen();
      expect(opened.title, question);
      expect(opened.client, 'FRONT-DESK');
      expect(
        [for (final item in opened.items) item.runtimeType],
        [OperatorMessage, AssistantProgress, AssistantText, ToolUse, Notice],
      );
      final use = opened.items.whereType<ToolUse>().single;
      expect(use.state, ToolState.done);
      expect(use.pictures.single.data, onePixel);
      expect(opened.toJson(), chat.toJson());

      server.answers.add((
        200,
        [
          piece({'content': 'Hello'}, 'stop'),
        ],
      ));
      final before = sent(1);
      await opened.say('And now?', completions(), client: 'LAPTOP');
      expect(sent().take(before.length), before);
      expect(
        jsonEncode(sent().last),
        allOf(contains('now LAPTOP'), contains('look again')),
      );
      expect(opened.items.whereType<OperatorMessage>().last.text, 'And now?');
    });

    test('a chat that ended in the middle of a tool can go on', () async {
      final started = Completer<void>();
      backend.answers['call_tool'] = (_) {
        started.complete();
        return Completer<Object?>().future;
      };
      server.answers.add((
        200,
        [
          piece({
            'tool_calls': [call('a', '{"command":"x"}')],
          }, 'tool_calls'),
        ],
      ));
      final running = chat.say('Go', completions());
      await started.future;
      await store.settled;
      final opened = await reopen();
      expect(opened.items.whereType<ToolUse>().single.state, ToolState.stopped);
      expect(opened.messages.last['role'], 'user');
      chat.stop();
      await running;
    });

    test('are renamed, found and deleted for good', () async {
      server.answers.add((
        200,
        [
          piece({'content': 'Hello'}, 'stop'),
        ],
      ));
      await chat.say('The printer is slow', completions(), client: 'DESK');
      store.rename(chat.id, 'Office');
      await store.settled;
      final other = ChatStore();
      await other.load(folder);
      expect(other.chats.single.title, 'Office');
      for (final words in ['office', 'desk', 'PRINTER is']) {
        expect(other.chats.single.matches(words), true, reason: words);
      }
      expect(other.chats.single.matches('scanner'), false);

      store.delete(chat.id);
      // What still runs does not bring it back.
      store.save(chat);
      await store.settled;
      expect(store.chats, isEmpty);
      expect(folder.listSync(), isEmpty);
    });

    test('a broken file does not hide the others', () async {
      File('${folder.path}/x.summary.json').writeAsStringSync('{"id"');
      store.save(chat..title = 'Good');
      await store.settled;
      final other = ChatStore();
      await other.load(folder);
      expect(other.chats.single.title, 'Good');
    });
  });
}
