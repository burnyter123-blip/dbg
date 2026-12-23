import 'package:flutter/material.dart';

import '../app_state.dart';
import 'connect_page.dart';
import 'home_page.dart';
import 'scope.dart';
import 'start_page.dart';
import 'theme.dart';

/// Where the operator begins, which depends on how far the connection is.
class FirstPage extends StatelessWidget {
  const FirstPage({super.key, required this.isVisible});

  final bool isVisible;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return AnimatedSwitcher(
      duration: context.motion(Motion.medium),
      switchInCurve: Motion.curve,
      child: state.agent != null
          ? const HomePage(key: ValueKey('home'))
          : state.phase == LinkPhase.connected
          ? const StartPage(key: ValueKey('start'), isFirst: true)
          : ConnectPage(key: const ValueKey('connect'), isVisible: isVisible),
    );
  }
}
