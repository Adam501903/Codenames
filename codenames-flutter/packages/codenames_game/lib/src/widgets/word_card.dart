import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'table_backdrop.dart';

/// One of the 25 cards. [color] is null while this player doesn't know it.
class WordCard extends StatefulWidget {
  const WordCard({
    super.key,
    required this.word,
    required this.color,
    required this.open,
    required this.selected,
    this.spymaster = false,
    this.onTap,
  });

  final String word;

  /// 'red', 'blue', 'neutral' or 'assassin'.
  final String? color;
  final bool open;
  final bool selected;

  /// Closed cards are filled with their color, and open ones step back.
  final bool spymaster;
  final VoidCallback? onTap;

  @override
  State<WordCard> createState() => _WordCardState();
}

class _WordCardState extends State<WordCard>
    with SingleTickerProviderStateMixin {
  static const _paper = Color(0xFFF3E9D7);

  /// 0: closed. 1: open. A card that was open on arrival doesn't move.
  late final _opening = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
      value: widget.open ? 1 : 0);

  /// First the color spreads from a dot...
  late final _spread = CurvedAnimation(
      parent: _opening, curve: const Interval(0, 0.6, curve: Curves.easeInOut));

  /// ...then the card pops.
  late final _pop = TweenSequence([
    for (final (from, to, weight) in const [
      (1.0, 1.0, 55.0),
      (1.0, 1.14, 15.0),
      (1.14, 0.95, 15.0),
      (0.95, 1.0, 15.0),
    ])
      TweenSequenceItem(tween: Tween(begin: from, end: to), weight: weight),
  ]).animate(_opening);

  @override
  void didUpdateWidget(WordCard old) {
    super.didUpdateWidget(old);
    if (widget.open && !old.open) _opening.forward(from: 0);
  }

  @override
  void dispose() {
    _spread.dispose();
    _opening.dispose();
    super.dispose();
  }

  static Color _fill(String color) => switch (color) {
        'red' => TableBackdrop.red,
        'blue' => TableBackdrop.blue,
        'assassin' => const Color(0xFF08080C),
        _ => const Color(0xFF7A6C56),
      };

  static IconData? _signOf(String? color) =>
      color == 'assassin' ? Icons.dangerous_rounded : null;

  Widget _closedFace() {
    // Under the spreading dot, an operative's card is still blank.
    final known = widget.open && !widget.spymaster ? null : widget.color;
    final fill = known == null ? _paper : _fill(known);
    final solid = widget.spymaster && known != null;
    return _face(
      fill: widget.selected
          ? gold
          : solid
              ? fill
              : Color.lerp(_paper, fill, known == null ? 0 : 0.22)!,
      edge: widget.selected
          ? Colors.white
          : solid
              ? Colors.white38
              : fill,
      text: solid ? Colors.white : TableBackdrop.ink,
      sign: _signOf(known),
      signColor: solid ? Colors.white : fill,
    );
  }

  Widget _openFace() {
    final fill = _fill(widget.color!);
    final done = widget.spymaster;
    return _face(
      fill: done ? Color.lerp(fill, TableBackdrop.ink, 0.7)! : fill,
      edge: done ? fill : Colors.white24,
      text: done ? Colors.white60 : Colors.white,
      sign: done ? Icons.check_rounded : _signOf(widget.color),
      signColor: Colors.white,
      struck: done,
    );
  }

  Widget _face({
    required Color fill,
    required Color edge,
    required Color text,
    required IconData? sign,
    required Color signColor,
    bool struck = false,
  }) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: edge, width: 3),
        ),
        child: Stack(
          children: [
            if (sign != null)
              Align(
                alignment: Alignment.topRight,
                child: Icon(sign, size: 12, color: signColor),
              ),
            Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  widget.word.toUpperCase(),
                  style: TextStyle(
                    color: text,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    decoration: struck ? TextDecoration.lineThrough : null,
                    decorationColor: text,
                    decorationThickness: 2,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: widget.onTap != null,
      selected: widget.selected,
      onTap: widget.onTap,
      label: [
        widget.word,
        if (widget.color case final color?) color,
        if (widget.open) 'open'
      ].join(', '),
      excludeSemantics: true,
      child: ScaleTransition(
        scale: _pop,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _closedFace(),
                if (widget.open)
                  ClipPath(clipper: _Dot(_spread), child: _openFace()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A circle that grows from the middle until it covers everything.
class _Dot extends CustomClipper<Path> {
  _Dot(this.size) : super(reclip: size);

  final Animation<double> size;

  @override
  Path getClip(Size box) => Path()
    ..addOval(Rect.fromCircle(
        center: box.center(Offset.zero),
        radius: size.value *
            math.sqrt(box.width * box.width + box.height * box.height) /
            2));

  @override
  bool shouldReclip(_Dot old) => old.size != size;
}
