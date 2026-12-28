import 'dart:math';

import 'package:flutter/material.dart';

import '../../assistant/voice.dart';
import '../../platform/speech.dart';
import '../../settings.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';

class VoiceText extends StatelessWidget {
  const VoiceText(this.voice, {super.key});

  final VoiceInput voice;

  @override
  Widget build(BuildContext context) {
    final hasText = voice.text.isNotEmpty;
    final style = context.text.bodyLarge!;
    return Semantics(
      liveRegion: true,
      button: hasText,
      hint: hasText ? 'Change the text before it is sent' : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: hasText ? voice.edit : null,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: context.isTouch ? 13 : 8),
          child: Text(
            hasText ? voice.text : 'Listening ...',
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: hasText
                ? style
                : style.copyWith(color: context.palette.faint),
          ),
        ),
      ),
    );
  }
}

class VoiceFooter extends StatelessWidget {
  const VoiceFooter({
    super.key,
    required this.voice,
    required this.speech,
    required this.settings,
    required this.onLanguage,
  });

  final VoiceInput voice;
  final SpeechInput speech;
  final Settings settings;
  final ValueChanged<String?> onLanguage;

  Future<void> _chooseLanguage(BuildContext context) async {
    final languages = await speech.languages();
    if (!context.mounted) return;
    final current = settings.speechLanguage;
    final own = languages.own.map((language) => language.name).join(', ');
    final chosen = await showSheet<(String?,)>(
      context,
      title: 'Language you speak',
      builder: (context) => Column(
        children: [
          LineButton(
            icon: Lucide.languages,
            title: 'Automatic',
            subtitle: own.isEmpty ? null : 'The languages of this phone: $own',
            isSelected: current == null,
            trailing: current == null ? Lucide.check : null,
            onTap: () => Navigator.pop(context, (null,)),
          ),
          for (final language in languages.all)
            LineButton(
              title: language.name,
              isSelected: current == language.tag,
              trailing: current == language.tag ? Lucide.check : null,
              onTap: () => Navigator.pop(context, (language.tag,)),
            ),
        ],
      ),
    );
    if (chosen != null) onLanguage(chosen.$1);
  }

  @override
  Widget build(BuildContext context) {
    final isSending = voice.phase == VoicePhase.sending;
    return Row(
      children: [
        Pill(icon: Lucide.x, label: 'Cancel', onPressed: voice.cancel),
        const SizedBox(width: 8),
        if (isSending)
          Expanded(
            child: Text(
              'Sending. Tap the text to change it.',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall,
            ),
          )
        else ...[
          Pill(
            icon: Lucide.languages,
            label: settings.speechLanguage ?? 'Automatic',
            tooltip: 'Language you speak',
            onPressed: () => _chooseLanguage(context),
          ),
          const Spacer(),
          VoiceLevel(voice.level),
          const SizedBox(width: 10),
        ],
      ],
    );
  }
}

class VoiceLevel extends StatelessWidget {
  const VoiceLevel(this.level, {super.key});

  final double level;

  static const _shape = [0.45, 0.8, 1.0, 0.7, 0.4];

  @override
  Widget build(BuildContext context) {
    final color = context.palette.ink;
    return ExcludeSemantics(
      child: SizedBox(
        height: 22,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final share in _shape)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: AnimatedContainer(
                  duration: context.motion(const Duration(milliseconds: 90)),
                  width: 3.5,
                  height: 4 + 18 * min(1, level * share * 1.4),
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
