import 'package:flutter/material.dart';

import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'action_icons.dart';

Future<String?> chooseIcon(
  BuildContext context, {
  required String current,
  required String category,
}) => showSheet<String>(
  context,
  title: 'Choose an icon',
  builder: (_) => _IconPicker(current: current, category: category),
);

class _IconPicker extends StatefulWidget {
  const _IconPicker({required this.current, required this.category});

  final String current;
  final String category;

  @override
  State<_IconPicker> createState() => _IconPickerState();
}

class _IconPickerState extends State<_IconPicker> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _choose(String name) {
    context.tick();
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = _search.text.toLowerCase().split(RegExp(r'[\s-]+'));
    final names = [
      for (final name in lucideByName.keys)
        if (words.every(name.contains)) name,
    ];
    final isChosen = lucideByName.containsKey(widget.current);
    final size = context.isTouch ? 52.0 : 44.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Inset(
          top: 4,
          child: SearchField(controller: _search, hint: 'Search icons'),
        ),
        Inset(
          top: 14,
          child: Row(
            children: [
              Icon(
                iconNamed(widget.current, category: widget.category),
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  isChosen
                      ? 'Chosen: ${widget.current}'
                      : widget.current.isEmpty
                      ? 'None chosen. The category decides.'
                      : 'This app has no icon called ${widget.current}.',
                  style: context.text.bodyMedium,
                ),
              ),
              if (widget.current.isNotEmpty) ...[
                const SizedBox(width: 10),
                Pill(label: 'Use none', onPressed: () => _choose('')),
              ],
            ],
          ),
        ),
        if (names.isEmpty)
          Inset(
            top: 18,
            bottom: 8,
            child: Text(
              'No icon has this name.',
              style: context.text.bodyMedium!.copyWith(color: palette.mute),
            ),
          )
        else
          Inset(
            top: 12,
            child: GridView.extent(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              maxCrossAxisExtent: size,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
              children: [
                for (final name in names)
                  _Cell(
                    name: name,
                    isChosen: name == widget.current,
                    onTap: () => _choose(name),
                  ),
              ],
            ),
          ),
        SizedBox(height: MediaQuery.viewInsetsOf(context).bottom),
      ],
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.name,
    required this.isChosen,
    required this.onTap,
  });

  final String name;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final radius = BorderRadius.circular(12);
    return Semantics(
      button: true,
      selected: isChosen ? true : null,
      label: name,
      child: Tooltip(
        message: name,
        excludeFromSemantics: true,
        child: Material(
          color: isChosen ? palette.main : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Icon(
              lucideByName[name],
              size: context.isTouch ? 22 : 19,
              color: isChosen ? palette.onMain : palette.ink,
            ),
          ),
        ),
      ),
    );
  }
}
