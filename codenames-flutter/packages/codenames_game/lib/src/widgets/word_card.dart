// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'table_backdrop.dart';

/// One of the 25 cards. [color] is null while this player doesn't know it.
class WordCard extends StatelessWidget {
  const WordCard({
    super.key,
    required this.word,
    required this.color,
    required this.open,
    required this.selected,
    this.onTap,
  });

  final String word;

  /// 'red', 'blue', 'neutral' or 'assassin'.
  final String? color;
  final bool open;
  final bool selected;
  final VoidCallback? onTap;

  static const _paper = Color(0xFFF3E9D7);

  /// The colors also have their own signs, for those who can't tell them apart.
  static const _signs = {
    'red': Icons.circle,
    'blue': Icons.square_rounded,
    'neutral': Icons.remove_rounded,
    'assassin': Icons.dangerous_rounded,
  };

  static Color _fill(String color) => switch (color) {
        'red' => TableBackdrop.red,
        'blue' => TableBackdrop.blue,
        'assassin' => const Color(0xFF08080C),
        _ => const Color(0xFF8A7B64),
      };

  @override
  Widget build(BuildContext context) {
    final known = color;
    final fill = known == null ? _paper : _fill(known);
    final text = open ? Colors.white : TableBackdrop.ink;
    return Semantics(
      button: onTap != null,
      selected: selected,
      onTap: onTap,
      label: [word, if (known != null) known, if (open) 'open'].join(', '),
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
            decoration: BoxDecoration(
              // A card the spymaster knows but nobody has opened is only edged in its color.
              color: open
                  ? fill
                  : selected
                      ? gold
                      : Color.lerp(_paper, fill, known == null ? 0 : 0.22),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? Colors.white
                    : open
                        ? Colors.white24
                        : fill,
                width: selected ? 4 : 3,
              ),
            ),
            child: Stack(
              children: [
                if (known != null)
                  Align(
                    alignment: Alignment.topRight,
                    child: Icon(_signs[known],
                        size: 12, color: open ? Colors.white : fill),
                  ),
                Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      word.toUpperCase(),
                      style: TextStyle(
                        color: text,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        shadows: const [],
                      ),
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
