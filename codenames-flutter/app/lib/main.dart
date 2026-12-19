// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'package:codenames_game/codenames_game.dart';

import 'lobby_flow.dart';

void main() {
  runApp(const CodenamesStandaloneApp());
}

class CodenamesStandaloneApp extends StatelessWidget {
  const CodenamesStandaloneApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Codenames',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3B82F6),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: TableBackdrop.ink,
        useMaterial3: true,
        fontFamily: roundFont,
      ),
      home: const LobbyBrowserPage(),
    );
  }
}
