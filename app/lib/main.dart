import 'package:flutter/material.dart';
import 'paths.dart';
import 'pipeline.dart' show StudyRun;
import 'screens/nav.dart';
import 'screens/studies_screen.dart';

void main() async {
  // Storage root first: every screen builds its paths in field initialisers
  // and cannot await, so this has to be settled before the first frame.
  WidgetsFlutterBinding.ensureInitialized();
  await initPaths();
  // In the background iOS suspends the app and may end it; a running
  // analysis then saves after every chunk instead of every sixth, so an
  // ended run loses one chunk at most.
  AppLifecycleListener(
    onStateChange: (s) => StudyRun.backgrounded =
        s == AppLifecycleState.paused || s == AppLifecycleState.hidden,
  );
  runApp(const ForegroundApp());
}

class ForegroundApp extends StatelessWidget {
  const ForegroundApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpaceSyntaxApp',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF10141A),
        useMaterial3: true,
      ),
      // Around the navigator, so shortcuts and the menu work on every
      // screen, not just the first (P12).
      builder: (context, child) => AppNavigation(child: child!),
      home: const StudiesScreen(),
    );
  }
}
