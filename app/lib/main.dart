import 'package:flutter/material.dart';
import 'paths.dart';
import 'pipeline.dart' show StudyRun;
import 'screens/nav.dart';
import 'screens/studies_screen.dart';
import 'screens/welcome_profile_screen.dart';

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
        fontFamily: 'IBMPlexSans',
        scaffoldBackgroundColor: const Color(0xFF10141A),
        useMaterial3: true,
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF3FB3C6),
          onPrimary: Color(0xFF0A1016),
          primaryContainer: Color(0xFF1A3A44),
          onPrimaryContainer: Color(0xFFD7F3F8),
          secondary: Color(0xFF8FD9E6),
          onSecondary: Color(0xFF0A1016),
          secondaryContainer: Color(0xFF1E2936),
          onSecondaryContainer: Color(0xFFEDF1F6),
          surface: Color(0xFF161B22),
          onSurface: Color(0xFFEDF1F6),
          onSurfaceVariant: Color(0xFF8B95A3),
          outline: Color(0xFF232A33),
          outlineVariant: Color(0xFF1D232C),
          error: Color(0xFFE24B3B),
          onError: Color(0xFFFFFFFF),
        ),
        dialogTheme: const DialogThemeData(
          backgroundColor: Color(0xFF161B22),
          surfaceTintColor: Colors.transparent,
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Color(0xFF161B22),
          surfaceTintColor: Colors.transparent,
        ),
        popupMenuTheme: const PopupMenuThemeData(
          color: Color(0xFF161B22),
          surfaceTintColor: Colors.transparent,
        ),
        sliderTheme: const SliderThemeData(
          activeTrackColor: Color(0xFF3FB3C6),
          inactiveTrackColor: Color(0xFF2A323D),
          thumbColor: Color(0xFFEDF1F6),
        ),
      ),
      // Around the navigator, so shortcuts and the menu work on every
      // screen, not just the first (P12).
      builder: (context, child) => AppNavigation(child: child!),
      home: const ProfileGate(child: StudiesScreen()),
    );
  }
}
