import 'package:flutter/material.dart';
import 'paths.dart';
import 'screens/studies_screen.dart';

void main() async {
  // Storage root first: every screen builds its paths in field initialisers
  // and cannot await, so this has to be settled before the first frame.
  WidgetsFlutterBinding.ensureInitialized();
  await initPaths();
  runApp(const ForegroundApp());
}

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
