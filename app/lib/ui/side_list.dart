import 'package:flutter/material.dart';

import '../app_state.dart';
import '../rescue/rescue.dart';
import 'navigation.dart';
import 'rescue/rescue_parts.dart';
import 'scope.dart';
import 'start/connection_state.dart';
import 'theme.dart';

class SideList extends StatelessWidget {
  const SideList({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final palette = context.palette;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      width: context.isPhone ? 268 : 236,
      decoration: BoxDecoration(
        color: palette.side,
        border: Border(right: BorderSide(color: palette.line)),
      ),
      padding: EdgeInsets.fromLTRB(12, 10, 12, 12 + bottom),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _First(),
            const SizedBox(height: 8),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverList.list(
                    children: [
                      if (state.rescue.isReady) ...[
                        const _Group('Rescue'),
                        for (final module in state.rescue.tools)
                          _RescueLine(module),
                        const _Group('Tools'),
                      ],
                      for (final page in AppPage.tools)
                        if (page != AppPage.screen || !state.rescue.isReady)
                          _PageLine(page),
                      const SizedBox(height: 14),
                      const _PageLine(AppPage.activity),
                    ],
                  ),
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (state.phase == LinkPhase.connected)
                          const _PageLine(AppPage.device),
                        if (state.dongleUpdate != null)
                          const _PageLine(AppPage.usb),
                        const _PageLine(AppPage.settings),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: StopPill(isWide: true),
            ),
          ],
        ),
      ),
    );
  }
}

class _First extends StatelessWidget {
  const _First();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final isOpen = Pages.of(context).page == AppPage.first;
    return Semantics(
      button: true,
      selected: isOpen,
      child: Material(
        color: isOpen ? context.palette.chosen : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: () => context.pages.jump(AppPage.first),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppPage.first.titleIn(state),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleMedium!.copyWith(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 7),
                ConnectionLine(
                  name: (agent) => agent.user,
                  style: context.text.labelSmall!.copyWith(fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
    child: Semantics(
      header: true,
      child: Text(
        name,
        style: context.text.labelSmall!.copyWith(
          fontWeight: FontWeight.w500,
          color: context.palette.mute,
        ),
      ),
    ),
  );
}

class _RescueLine extends StatelessWidget {
  const _RescueLine(this.module);

  final RescueModule module;

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    return _Line(
      icon: rescueIcon(module),
      title: module.name,
      more: rescueProgress(rescue, module),
      color: context.palette.ink,
      isOpen: module.isOpen(Pages.of(context).page, rescue),
      onTap: () {
        rescue.show(module);
        context.pages.jump(module.page);
      },
    );
  }
}

class _PageLine extends StatelessWidget {
  const _PageLine(this.page);

  final AppPage page;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final shown = Pages.of(context).page;
    final isOpen =
        shown == page ||
        page == AppPage.actions &&
            (shown == AppPage.action ||
                shown == AppPage.editor ||
                shown == AppPage.sources);
    return _Line(
      icon: page.icon,
      title: page.titleIn(state),
      color: page.isUsefulIn(state)
          ? context.palette.ink
          : context.palette.mute,
      isOpen: isOpen,
      onTap: () => context.pages.jump(page),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.title,
    required this.color,
    required this.isOpen,
    required this.onTap,
    this.more,
  });

  final IconData icon;
  final String title;
  final Color color;
  final bool isOpen;
  final VoidCallback onTap;

  final String? more;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      selected: isOpen,
      button: true,
      child: Material(
        color: isOpen ? palette.chosen : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: () {
            context.tick();
            onTap();
          },
          child: Container(
            constraints: BoxConstraints(
              minHeight: context.isPhone ? touchTarget : 36,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleSmall!.copyWith(
                      color: color,
                      height: 1.2,
                      fontWeight: isOpen ? const FontWeight(550) : null,
                    ),
                  ),
                ),
                if (more case final more?)
                  Text(
                    more,
                    style: context.text.labelSmall!.copyWith(
                      color: palette.mute,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
