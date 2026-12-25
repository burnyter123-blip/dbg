import 'package:flutter/material.dart';

import '../assistant/model_api.dart';
import '../assistant/providers.dart';
import 'icons.dart';
import 'provider_setup.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// Every model of every connected provider. The chat goes on with the chosen
/// one.
Future<void> chooseModel(BuildContext context) => showSheet<void>(
  context,
  title: 'Model',
  builder: (_) => _ModelPicker(page: context),
);

/// Names the model that answers, and changes it.
class ModelButton extends StatelessWidget {
  const ModelButton({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final model = settings.modelOf(settings.provider);
    return Pill(
      label: model?.name ?? 'Choose a model',
      tooltip: 'Choose the model',
      trailing: Lucide.chevronDown,
      onPressed: () => chooseModel(context),
    );
  }
}

class _ModelPicker extends StatefulWidget {
  const _ModelPicker({required this.page});

  /// Stays when the sheet is closed.
  final BuildContext page;

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  final _search = TextEditingController();
  final _problems = <Provider, String>{};

  /// Some providers have hundreds.
  static const _mostShown = 30;
  static const _searchFrom = 9;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    final state = AppScope.read(widget.page);
    for (final provider in state.settings.connected) {
      _refresh(state.providers, provider);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh(Providers providers, Provider provider) async {
    try {
      await providers.loadModels(provider);
    } on AssistantException catch (problem) {
      if (mounted) setState(() => _problems[provider] = problem.message);
    }
  }

  void _choose(Provider provider, String model) {
    context.tick();
    AppScope.read(context).settings.choose(provider, model);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final connected = settings.connected.toList();
    final count = connected.fold(
      0,
      (sum, p) => sum + settings.modelsOf(p).length,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (count >= _searchFrom)
          Inset(
            top: 4,
            bottom: 4,
            child: SearchField(controller: _search, hint: 'Search models'),
          ),
        for (final (index, provider) in connected.indexed)
          ..._group(settings.modelsOf(provider), provider, isFirst: index == 0),
        const SizedBox(height: 10),
        LineButton(
          icon: Lucide.plus,
          title: 'Add a provider',
          trailing: null,
          onTap: () {
            Navigator.pop(context);
            addProvider(widget.page);
          },
        ),
      ],
    );
  }

  Iterable<Widget> _group(
    List<ModelInfo> models,
    Provider provider, {
    required bool isFirst,
  }) sync* {
    final settings = AppScope.of(context).settings;
    final chosen = settings.provider == provider
        ? settings.modelOf(provider)
        : null;
    final search = _search.text.trim();
    final words = search.toLowerCase();
    final matching = [
      for (final model in models)
        if ('${model.name} ${model.id} ${provider.title}'
            .toLowerCase()
            .contains(words))
          model,
    ];
    // The chosen one is not lost among many.
    final shown = [
      if (chosen != null &&
          words.isEmpty &&
          !matching.take(_mostShown).any((model) => model.id == chosen.id))
        chosen,
      ...matching.take(_mostShown),
    ];
    // A server does not always know its models, but the operator does.
    final isUnknown =
        words.isNotEmpty &&
        provider != Provider.claude &&
        !models.any((model) => model.id == search);
    if (words.isNotEmpty && shown.isEmpty && !isUnknown) return;
    yield Heading(provider.title, top: isFirst ? 10 : 20);
    if (_problems[provider] case final problem?) {
      yield Inset(bottom: 8, child: Note(problem));
    }
    for (final model in shown) {
      final isChosen = model.id == chosen?.id;
      yield LineButton(
        title: model.name,
        subtitle: model.name == model.id ? null : model.id,
        isSelected: isChosen,
        trailing: isChosen ? Lucide.check : null,
        onTap: () => _choose(provider, model.id),
      );
    }
    if (matching.length > _mostShown) {
      yield Inset(
        top: 6,
        child: Text(
          '${matching.length - _mostShown} more. Search to find them.',
          style: context.text.bodySmall,
        ),
      );
    }
    if (isUnknown) {
      yield LineButton(
        icon: Lucide.plus,
        title: 'Use “$search”',
        subtitle: 'If ${provider.title} has a model with exactly this name',
        trailing: null,
        onTap: () => _choose(provider, search),
      );
    } else if (models.isEmpty && words.isEmpty) {
      yield Inset(
        child: Text(
          'No models were found. Search for one by its name to use it.',
          style: context.text.bodySmall,
        ),
      );
    }
  }
}
