import 'dart:async';

import 'package:flutter/material.dart';

import '../catalog.dart';
import 'frame.dart';
import 'icons.dart';
import 'logos.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The logo of a system in one colour, or the first letter of its name.
class SystemLogo extends StatelessWidget {
  const SystemLogo(this.system, {super.key});

  final PcSystem system;

  static const _own = {
    'windows': Lucide.grid2x2,
    'terminal': Lucide.squareTerminal,
  };

  @override
  Widget build(BuildContext context) {
    final size = context.isTouch ? 22.0 : 17.0;
    final color = context.palette.ink;
    final icon = _own[system.logo] ?? logos[system.logo];
    return ExcludeSemantics(
      child: icon != null
          ? Icon(icon, size: size, color: color)
          : Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: Text(
                system.name[0],
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: size * 0.6,
                  height: 1,
                  fontWeight: FontWeight.w700,
                  color: context.palette.page,
                ),
              ),
            ),
    );
  }
}

/// The bar of a page on computers that leads back to the one before.
List<Widget> barWithBack(BuildContext context, AppPage page) => [
  IconButton(
    tooltip: 'Back',
    icon: const Icon(Lucide.arrowLeft),
    onPressed: context.pages.back,
  ),
  Expanded(
    child: Semantics(
      header: true,
      child: Text(page.title, style: context.text.titleMedium),
    ),
  ),
];

/// The catalog: the operator says what the PC runs.
class SystemsPage extends StatefulWidget {
  const SystemsPage({super.key});

  @override
  State<SystemsPage> createState() => _SystemsPageState();
}

class _SystemsPageState extends State<SystemsPage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _choose(PcSystem system, {Desktop? desktop}) async {
    if (desktop == null && system.asksForDesktop) {
      desktop = await _askForDesktop(system);
      if (desktop == null) return;
    }
    if (!mounted) return;
    context.tick();
    unawaited(AppScope.read(context).choose(PcChoice(system, desktop)));
    context.pages.back();
    _search.clear();
    setState(() {});
  }

  Future<Desktop?> _askForDesktop(PcSystem system) => showSheet<Desktop>(
    context,
    title: 'Which desktop?',
    subtitle: system.name,
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final desktop in system.desktops)
          LineButton(
            title: desktop.name,
            subtitle: desktop.note,
            wraps: true,
            trailing: null,
            onTap: () => Navigator.pop(context, desktop),
          ),
      ],
    ),
  );

  Future<void> _help() async {
    final id = await showSheet<String>(
      context,
      title: 'What does the PC show?',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (title, text, id) in const [
            (
              'A button with four squares in the bar at the bottom',
              'This is Windows.',
              'windows',
            ),
            (
              'Only text, and no mouse pointer',
              'Choose Bare Linux. You sign in there with a user name.',
              'bare-linux',
            ),
            (
              'Something else',
              'The settings name the system below “About” or “Info”. If it '
                  'is not in the list, choose Other Linux and the desktop.',
              'other-linux',
            ),
          ])
            LineButton(
              title: title,
              subtitle: text,
              wraps: true,
              onTap: () => Navigator.pop(context, id),
            ),
        ],
      ),
    );
    if (id == null || !mounted) return;
    await _choose(AppScope.read(context).catalog!.find(id)!);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final catalog = state.catalog;
    final found = catalog?.search(_search.text) ?? const <PcSystem>[];
    final isSearching = _search.text.trim().isNotEmpty;
    return PageFrame(
      page: AppPage.systems,
      bar: barWithBack(context, AppPage.systems),
      child: PageScroll(
        children: [
          Inset(
            bottom: 6,
            child: TextField(
              controller: _search,
              autofocus: context.isWide,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              style: context.text.bodyLarge,
              decoration: InputDecoration(
                hintText: 'Search',
                prefixIcon: Icon(
                  Lucide.search,
                  size: context.isTouch ? 20 : 16,
                  color: context.palette.mute,
                ),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (found.isNotEmpty) _choose(found.first);
              },
            ),
          ),
          if (catalog == null)
            const Inset(top: 20, child: Note('The catalog is not there yet.'))
          else if (isSearching) ...[
            for (final system in found) _buildLine(system),
            if (found.isEmpty) ...[
              Inset(
                top: 14,
                bottom: 10,
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    'Nothing found. This one covers the rest:',
                    style: context.text.bodyLarge!.copyWith(
                      color: context.palette.mute,
                    ),
                  ),
                ),
              ),
              _buildLine(catalog.find('other-linux')!),
            ],
          ] else ...[
            if (state.choices case final recent when recent.isNotEmpty) ...[
              const Heading('Last used', top: 14),
              for (final (index, choice) in recent.indexed)
                LineButton(
                  leading: SystemLogo(choice.system),
                  title: choice.system.name,
                  subtitle: choice.detail,
                  isSelected: index == 0,
                  trailing: index == 0 ? Lucide.check : null,
                  onTap: () => _choose(choice.system, desktop: choice.desktop),
                ),
            ],
            const Heading('Common', top: 14),
            for (final system in catalog.systems)
              if (system.isCommon) _buildLine(system),
            LineButton(
              icon: Lucide.info,
              title: 'Not sure?',
              subtitle: 'What the PC shows tells which one it is',
              onTap: _help,
            ),
            for (final MapEntry(key: id, value: name)
                in catalog.families.entries)
              if (_familyOf(catalog, id) case final systems
                  when systems.isNotEmpty) ...[
                Heading(name),
                for (final system in systems) _buildLine(system),
              ],
          ],
        ],
      ),
    );
  }

  /// Without the common ones, which are above.
  static List<PcSystem> _familyOf(Catalog catalog, String id) => [
    for (final system in catalog.systems)
      if (system.family == id && !system.isCommon) system,
  ];

  Widget _buildLine(PcSystem system) => LineButton(
    leading: SystemLogo(system),
    title: system.name,
    subtitle: switch (system) {
      PcSystem(id: 'other-linux' || 'bare-linux', :final note) => note,
      PcSystem(isWindows: true) => null,
      _ => system.desktopNames,
    },
    trailing: null,
    onTap: () => _choose(system),
  );
}
