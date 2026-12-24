import 'package:flutter/material.dart';

import '../app_state.dart';
import 'connection_state.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';

/// The connection and all pages, for computers and tablets.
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
                      for (final page in AppPage.tools) _PageLine(page),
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
                        if (state.agent case final agent?)
                          _SessionCode(agent.sessionCode),
                        if (state.phase == LinkPhase.connected)
                          const _PageLine(AppPage.device),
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

/// The PC or what is missing on the way to it. Leads to the first page.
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

class _SessionCode extends StatelessWidget {
  const _SessionCode(this.code);

  final String code;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Must match the window on the PC',
    child: Padding(
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Session code', style: context.text.labelSmall),
          SelectableText(
            code,
            maxLines: 1,
            style: monospace.copyWith(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w500,
              color: context.palette.ink,
            ),
          ),
        ],
      ),
    ),
  );
}

class _PageLine extends StatelessWidget {
  const _PageLine(this.page);

  final AppPage page;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final palette = context.palette;
    final shown = Pages.of(context).page;
    final isOpen =
        shown == page ||
        page == AppPage.actions &&
            (shown == AppPage.action || shown == AppPage.editor);
    final color = page.isUsefulIn(state) ? palette.ink : palette.mute;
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
            context.pages.jump(page);
          },
          child: Container(
            constraints: BoxConstraints(
              minHeight: context.isPhone ? touchTarget : 36,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Icon(page.icon, size: 17, color: color),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    page.titleIn(state),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleSmall!.copyWith(
                      color: color,
                      height: 1.2,
                      fontWeight: isOpen ? const FontWeight(550) : null,
                    ),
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
