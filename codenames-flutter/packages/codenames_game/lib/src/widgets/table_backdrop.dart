import 'package:flutter/widgets.dart';

/// Full and round. Text that replaces its theme's style, such as a button's, has to name it.
const roundFont = 'packages/codenames_game/Fredoka';

const gold = Color(0xFFFFD166);

/// The dark table everything lies on, and the colors that go with it.
class TableBackdrop extends StatelessWidget {
  const TableBackdrop({super.key, this.child});

  final Widget? child;

  static const ink = Color(0xFF0E1728);
  static const panel = Color(0xFF1B2B45);
  static const line = Color(0xFF7F97BD);
  static const red = Color(0xFFC8323B);
  static const blue = Color(0xFF2563C9);

  static Color of(String team) => team == 'red' ? red : blue;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF3A1826), ink, Color(0xFF10294F)],
          ),
        ),
        child: SizedBox.expand(child: child),
      );
}
