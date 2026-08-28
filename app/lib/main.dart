import 'package:flutter/material.dart';
import 'screens/studies_screen.dart';

void main() => runApp(const ForegroundApp());

class ForegroundApp extends StatelessWidget {
  const ForegroundApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpaceSyntaxApp',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF10141A),
        useMaterial3: true,
      ),
      home: const StudiesScreen(),
    );
  }
}
