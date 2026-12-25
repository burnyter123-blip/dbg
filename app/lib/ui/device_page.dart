import 'package:flutter/material.dart';

import '../core/backend.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_view.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

class DevicePage extends StatelessWidget {
  const DevicePage({super.key});

  Future<void> _changeDrive(BuildContext context, String current) async {
    final backend = AppScope.read(context).backend;
    final image = await askText(
      context,
      title: 'Drive of the dongle',
      note:
          'agent, none, or the name of an image on the SD card that the PC '
          'can start from. The drive disappears from the PC and comes back.',
      action: 'Change',
      initial: current,
    );
    if (image == null || !context.mounted) return;
    await guarded(context, backend.operate('set_msc_image', {'image': image}));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final status = state.status;
    final agent = state.agent;
    void refresh() => guarded(context, state.backend.call('refresh_status'));
    return PageFrame(
      page: AppPage.device,
      action: RoundButton(
        icon: Lucide.refreshCw,
        tooltip: 'Refresh',
        onPressed: refresh,
      ),
      child: PageScroll(
        maxWidth: 520,
        children: [
          if (state.connectionNote case final note?)
            Inset(bottom: 8, child: Note(note, isProblem: false)),
          const Heading('Dongle', top: 0),
          if (status == null)
            const Inset(child: Text('Waiting for the dongle to answer.'))
          else ...[
            Fact('Firmware', status.firmware),
            Fact('SD card', status.cardPresent ? 'Inserted' : 'Missing'),
            Fact(
              'Serial port',
              status.agentConnected ? 'Opened by the agent' : 'Not in use',
            ),
            Fact(
              'Drive',
              status.image,
              action: Pill(
                label: 'Change',
                tooltip: 'Change the drive',
                onPressed: () => _changeDrive(context, status.image),
              ),
            ),
          ],
          if (status?.network case final network?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LineButton(
                icon: network.isEnabled ? Lucide.wifi : Lucide.wifiOff,
                title: 'Network for the PC',
                subtitle: network.summary,
                onTap: () => context.pages.open(AppPage.network),
              ),
            ),
          if (agent != null) ...[
            const Heading('PC'),
            Fact('Name', agent.name),
            Fact('System', '${agent.osVersion}, ${agent.arch}'),
            Fact('User', '${agent.user}, ${agent.rights}'),
            Fact('Shells', agent.shells.map(shellName).join(', ')),
          ],
          const SizedBox(height: 28),
          if (agent != null && status != null && status.cardPresent)
            Inset(
              bottom: 10,
              child: OutlinedButton(
                onPressed: () async {
                  final started = await startRescueMode(context);
                  if (started && context.mounted) {
                    context.pages.open(AppPage.first);
                  }
                },
                child: const FitText('Rescue mode'),
              ),
            ),
          if (agent != null)
            Inset(
              bottom: 10,
              child: OutlinedButton(
                onPressed: () => context.pages.open(AppPage.start),
                child: const FitText('Start the agent again'),
              ),
            ),
          if (context.isWide)
            Inset(
              bottom: 10,
              child: OutlinedButton(
                onPressed: refresh,
                child: const FitText('Refresh'),
              ),
            ),
          Inset(
            child: OutlinedButton(
              onPressed: state.disconnect,
              style: OutlinedButton.styleFrom(
                foregroundColor: context.palette.bad,
              ),
              child: const FitText('Disconnect'),
            ),
          ),
          Inset(
            top: 18,
            child: Text(
              'If a paired phone gets lost, hold the button on the dongle for '
              '10 seconds. It then forgets all paired devices.',
              textAlign: TextAlign.center,
              style: context.text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
