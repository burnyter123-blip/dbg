import '../actions/runner.dart';
import 'model_api.dart';

class ProviderAssistant implements ActionAssistant {
  const ProviderAssistant(this._api);

  final ModelApi Function() _api;

  static const _system =
      'You answer one question inside an automated IT support action. You '
      'have no tools and cannot run or change anything. Answer with exactly '
      'what is asked for, in plain text: no greeting, no Markdown, no code '
      'fence, and no explanation unless the question asks for one.';

  @override
  Future<String> answer(String prompt, {required Future<void> stop}) async {
    final api = _api();
    final reply = await api.send(
      ModelRequest(
        chat: 'action',
        system: _system,
        tools: const [],
        messages: [
          {'role': 'user', 'content': prompt},
        ],
      ),
      listener: const _Silent(),
      stop: stop,
    );
    if (reply.stopReason == 'refusal') {
      throw AssistantException('${api.name} declined this request.');
    }
    final text = [
      for (final part in reply.content)
        if (part['type'] == 'text') part['text']! as String,
    ].join();
    if (text.trim().isEmpty) {
      throw AssistantException('${api.name} sent an empty reply.');
    }
    return text;
  }
}

class _Silent implements ReplyListener {
  const _Silent();

  @override
  void restarted() {}

  @override
  void text(String delta) {}

  @override
  void progress(String delta) {}
}
