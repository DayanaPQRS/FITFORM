import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/splash_screen.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.charcoalBg,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const FitFormApp());
}

class FitFormApp extends StatelessWidget {
  const FitFormApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FitForm Mobile',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppColors.charcoalBg,
        primaryColor: AppColors.spinachGreen,
        colorScheme: const ColorScheme.dark(
          primary: AppColors.spinachGreen,
          secondary: AppColors.spinachGreenLight,
          surface: AppColors.charcoalSurface,
          error: AppColors.warningRed,
        ),
        useMaterial3: true,
      ),
      home: const SplashScreen(),
    );
  }
}
