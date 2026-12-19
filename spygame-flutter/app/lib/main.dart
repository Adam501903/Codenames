// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'package:spy_game/spy_game.dart';

import 'lobby_flow.dart';

void main() {
  runApp(const SpyGameStandaloneApp());
}

class SpyGameStandaloneApp extends StatelessWidget {
  const SpyGameStandaloneApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpyGame',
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
