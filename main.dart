import 'package:flutter/material.dart';
import 'map_screen.dart';

void main() => runApp(const DarijaGpsApp());

class DarijaGpsApp extends StatelessWidget {
  const DarijaGpsApp({super.key});

  ThemeData _theme(Brightness b) => ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00695C),
          brightness: b,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Darija GPS',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const MapScreen(),
    );
  }
}
