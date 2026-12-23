import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'screens/login_screen.dart';
import 'l10n.dart';
import 'app_config.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // App 默认横屏。
  SystemChrome.setPreferredOrientations(
      [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  runApp(const IptvPlayerApp());
}

class IptvPlayerApp extends StatelessWidget {
  const IptvPlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF3B82F6);
    return MaterialApp(
      title: isTvApp ? tr('IPTV 电视版', 'IPTV TV') : tr('IPTV 播放器', 'IPTV Player'),
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark),
        scaffoldBackgroundColor: const Color(0xFF0E1116),
        // 电视上用遥控器时，选中的那一项要看得清楚。
        focusColor: isTvApp ? accent.withValues(alpha: 0.38) : null,
      ),
      home: const LoginScreen(),
    );
  }
}
