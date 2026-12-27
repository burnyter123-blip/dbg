import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_view.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

class StartImage {
  const StartImage(this.name, this.size, {required this.isDiskToo});

  factory StartImage.fromJson(Map<String, Object?> json) => StartImage(
    json['name'] as String,
    (json['size'] as num).toInt(),
    isDiskToo: json['disk'] as bool,
  );

  final String name;
  final int size;
  final bool isDiskToo;

  bool get isIso => name.endsWith('.iso');
  bool get fitsDisk => !isIso || isDiskToo;
  bool get isDiscByItself => isIso && !isDiskToo;
}

String mediumName({required bool isDisc}) => isDisc ? 'DVD drive' : 'USB stick';

class MediaPage extends StatefulWidget {
  const MediaPage({super.key});

  @override
  State<MediaPage> createState() => _MediaPageState();
}

class _MediaPageState extends State<MediaPage> {
  List<StartImage>? _images;
  String? _problem;
  bool _isLoading = false;
  bool _isChanging = false;
  bool? _hadCard;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final status = AppScope.of(context).status;
    if (status != null && status.cardPresent != _hadCard) {
      _hadCard = status.cardPresent;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  Future<void> _load() async {
    if (_isLoading || !mounted) return;
    setState(() => _isLoading = true);
    List<StartImage>? images;
    String? problem;
    try {
      final result = await AppScope.read(context).backend.call('list_images');
      if (result case {'images': final List<Object?> found}) {
        images = [
          for (final image in found)
            StartImage.fromJson(image! as Map<String, Object?>),
        ].where((image) => image.name != 'rescue.iso').toList();
      }
    } on BackendException catch (found) {
      problem = found.message.contains('unknown method')
          ? 'The firmware of this dongle cannot do this yet. Write the '
                'current firmware to it.'
          : switch (found.message) {
              'there is no SD card' => 'There is no SD card in the dongle.',
              'the SD card is open over USB' =>
                'The SD card is open over USB. Finish there first.',
              final other => other,
            };
    }
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _images = images;
      _problem = problem;
    });
  }

  Future<void> _change(Map<String, Object?> arguments) async {
    if (_isChanging) return;
    setState(() => _isChanging = true);
    await guarded(
      context,
      AppScope.read(context).backend.operate('set_msc_image', arguments),
    );
    if (mounted) setState(() => _isChanging = false);
  }

  Future<void> _choose(StartImage image) async {
    final isDisc = await _askHow(context, image);
    if (isDisc == null || !mounted) return;
    await _change({'image': image.name, 'as': isDisc ? 'disc' : 'disk'});
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.phase != LinkPhase.connected) {
      return const NoAgent(page: AppPage.media);
    }
    final status = state.status;
    final inserted = status != null && status.hasImageIn ? status : null;
    final images = _images;
    return PageFrame(
      page: AppPage.media,
      action: RoundButton(
        icon: Lucide.refreshCw,
        tooltip: 'Read the card again',
        onPressed: _isLoading ? null : _load,
      ),
      child: PageScroll(
        maxWidth: 520,
        children: [
          if (inserted != null)
            _Inserted(
              status: inserted,
              onTakeOut: _isChanging ? null : () => _change({'image': 'agent'}),
            )
          else
            const PageIntro(
              title: 'Start the PC from an image',
              text:
                  'The dongle acts as a DVD drive or a USB stick with the '
                  'image in it. The PC starts from it as from the real thing.',
            ),
          if (_problem case final problem?)
            Inset(top: 20, child: Note(problem))
          else ...[
            Heading(inserted == null ? 'Images on the SD card' : 'Another one'),
            if (images == null)
              const Inset(top: 6, child: Text('Reading the card.'))
            else if (images.isEmpty)
              const Inset(top: 6, child: Text('There are none yet.'))
            else
              for (final image in images)
                LineButton(
                  icon: image.isIso ? Lucide.disc : Lucide.hardDrive,
                  title: image.name,
                  subtitle:
                      '${formatSize(image.size)}, '
                      '${image.isIso ? 'ISO' : 'Image'}',
                  isSelected: image.name == inserted?.image,
                  trailing: image.name == inserted?.image
                      ? Lucide.check
                      : Lucide.chevronRight,
                  onTap: _isChanging ? null : () => _choose(image),
                ),
          ],
          if (context.isWide)
            Inset(
              top: 12,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Pill(
                  label: 'Read the card again',
                  icon: Lucide.refreshCw,
                  onPressed: _isLoading ? null : _load,
                ),
              ),
            ),
          Inset(
            top: 22,
            child: state.dongleUpdate == null
                ? Text(
                    'Images are put on the card with the app on Linux or '
                    'Android, under "Firmware over USB".',
                    style: context.text.bodySmall,
                  )
                : Note(
                    'Add or remove images under "Firmware over USB", with '
                    'the dongle plugged into this device.',
                    isProblem: false,
                    action: Pill(
                      label: 'Open',
                      onPressed: () => context.pages.open(AppPage.usb),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Inserted extends StatelessWidget {
  const _Inserted({required this.status, required this.onTakeOut});

  final DeviceStatus status;
  final VoidCallback? onTakeOut;

  @override
  Widget build(BuildContext context) {
    final medium = mediumName(isDisc: status.imageIsDisc);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageIntro(
          title: '${status.image} is in',
          text:
              'The dongle is a $medium with this image. It stays that way '
              'until you take it out, also when the PC restarts.',
        ),
        const GuideStep(1, 'Restart the PC, or switch it on.'),
        const GuideStep(
          2,
          'Open its boot menu (often F12, F8, F9, F11 or Esc) and choose '
          'rdbg.',
        ),
        Inset(
          top: 14,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Pill(
                label: 'Keyboard',
                icon: Lucide.keyboard,
                isMain: true,
                onPressed: () => context.pages.open(AppPage.input),
              ),
              Pill(label: 'Take it out', onPressed: onTakeOut),
            ],
          ),
        ),
        Inset(
          top: 14,
          child: Text(
            'It is slow: about 1 MB per second. A Windows setup copies for '
            'over an hour.',
            style: context.text.bodySmall,
          ),
        ),
      ],
    );
  }
}

Future<bool?> _askHow(BuildContext context, StartImage image) {
  var isDisc = image.isDiscByItself;
  return showSheet<bool>(
    context,
    title: image.name,
    subtitle: formatSize(image.size),
    builder: (context) => StatefulBuilder(
      builder: (context, rebuild) {
        Widget way({
          required bool asDisc,
          required IconData icon,
          required String text,
          String? obstacle,
        }) => LineButton(
          icon: icon,
          title: mediumName(isDisc: asDisc),
          subtitle: obstacle ?? text,
          note: obstacle == null && asDisc == image.isDiscByItself
              ? 'Fits this image'
              : null,
          wraps: true,
          isMuted: obstacle != null,
          isSelected: isDisc == asDisc,
          trailing: isDisc == asDisc ? Lucide.check : null,
          onTap: obstacle != null
              ? null
              : () {
                  context.tick();
                  rebuild(() => isDisc = asDisc);
                },
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            way(
              asDisc: true,
              icon: Lucide.disc,
              text: 'Every ISO starts like this, Windows too.',
              obstacle: image.isIso
                  ? null
                  : 'Only an ISO can be in a DVD drive.',
            ),
            way(
              asDisc: false,
              icon: Lucide.usb,
              text:
                  'For images that are laid out for a stick. Most PCs find '
                  'it more easily.',
              obstacle: image.fitsDisk
                  ? null
                  : 'This ISO is not laid out for a stick.',
            ),
            Inset(
              top: 14,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, isDisc),
                child: const FitText('Put it in'),
              ),
            ),
          ],
        );
      },
    ),
  );
}
