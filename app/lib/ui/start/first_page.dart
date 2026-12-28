import 'package:flutter/material.dart';

import '../../app_state.dart';
import '../scope.dart';
import '../theme.dart';
import 'connect_page.dart';
import 'home_page.dart';
import 'start_page.dart';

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
