import 'dart:math';
import 'package:flutter/material.dart';
import '../models/user_model.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/fitform_logo.dart';
import 'login_screen.dart';
import 'main_navigation_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  final AuthService _authService = AuthService();
  late final AnimationController _controller;

  late final Animation<double> _barExpandAnim;
  late final Animation<double> _platesSlideAnim;
  late final Animation<double> _liftCycleAnim;
  late final Animation<double> _pulseRingAnim;
  late final Animation<double> _brandFadeAnim;
  late final Animation<Offset> _brandSlideAnim;
  late final Animation<double> _progressAnim;

  late final Future<UserModel?> _authFuture;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();

    // Cek sesi login secara paralel saat animasi berjalan
    _authFuture = _authService.checkAndHandleWebCallback();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2300),
    );

    // 1. Batang pegangan memanjang dari pusat (0% - 24%)
    _barExpandAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.24, curve: Curves.easeOutCubic),
    );

    // 2. Pelat beban meluncur masuk mengunci ke batang (14% - 44%)
    _platesSlideAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.14, 0.44, curve: Curves.easeOutBack),
    );

    // 3. Gerakan angkat dumbbell 1 repetisi atletik (44% - 88%)
    _liftCycleAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.44, 0.88, curve: Curves.easeInOutSine),
    );

    // 4. Gelombang cincin sensor Hijau Bayam di latar (28% - 92%)
    _pulseRingAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.28, 0.92, curve: Curves.easeOut),
    );

    // 5. Reveal logo FITFORM. & tagline (40% - 76%)
    _brandFadeAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.40, 0.76, curve: Curves.easeOut),
    );
    _brandSlideAnim = Tween<Offset>(
      begin: const Offset(0, 0.28),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.40, 0.76, curve: Curves.easeOutCubic),
      ),
    );

    // 6. Progress bar halus di bagian bawah
    _progressAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.08, 0.96, curve: Curves.easeInOut),
    );

    _runSplashSequence();
  }

  Future<void> _runSplashSequence() async {
    final animFuture = _controller.forward().orCancel.catchError((_) {});
    final results = await Future.wait<dynamic>([
      animFuture,
      _authFuture,
    ]);

    if (!mounted || _navigated) return;
    _navigated = true;

    final UserModel? user = results[1] as UserModel?;
    final Widget nextPage = (user != null)
        ? MainNavigationScreen(user: user)
        : const LoginScreen();

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 420),
        pageBuilder: (_, __, ___) => nextPage,
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
            child: child,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.charcoalBg,
      body: SafeArea(
        child: Stack(
          children: [
            // Latar radial glow halus Hijau Bayam di tengah
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (_, __) {
                  final glowOpacity = 0.08 + (0.08 * sin(_controller.value * pi));
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0, -0.14),
                        radius: 0.75,
                        colors: [
                          AppColors.spinachGreen.withOpacity(glowOpacity),
                          AppColors.charcoalBg,
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

            // Konten Utama Tengah: Animasi Dumbbell + Logo FITFORM.
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 220,
                    height: 170,
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (_, __) {
                        return CustomPaint(
                          painter: _AnimatedDumbbellPainter(
                            barProgress: _barExpandAnim.value,
                            platesProgress: _platesSlideAnim.value,
                            liftProgress: _liftCycleAnim.value,
                            pulseProgress: _pulseRingAnim.value,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Brand Logo FITFORM. + Tagline
                  FadeTransition(
                    opacity: _brandFadeAnim,
                    child: SlideTransition(
                      position: _brandSlideAnim,
                      child: Column(
                        children: [
                          const FitformLogo(
                            fontSize: 44,
                            letterSpacing: 3.5,
                            showIcon: false,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Latihan Lebih Cerdas. Gerakan Lebih Baik.',
                            style: AppTypography.roboto(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textMuted,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Progress Bar Tipis & Footer AIoT di Bawah
            Positioned(
              left: 48,
              right: 48,
              bottom: 36,
              child: AnimatedBuilder(
                animation: _progressAnim,
                builder: (_, __) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _progressAnim.value,
                          minHeight: 3.5,
                          backgroundColor: AppColors.charcoalElevated,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            AppColors.spinachGreenLight,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'SMART DUMBBELL • MEDIAPIPE POSE',
                        style: AppTypography.roboto(
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textDim,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// CustomPainter Animasi Dumbbell Atletik FITFORM (Perakitan + Angkatan + Sensor Pulse)
class _AnimatedDumbbellPainter extends CustomPainter {
  final double barProgress;
  final double platesProgress;
  final double liftProgress;
  final double pulseProgress;

  _AnimatedDumbbellPainter({
    required this.barProgress,
    required this.platesProgress,
    required this.liftProgress,
    required this.pulseProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final baseCy = size.height * 0.48;

    // 1. Gelombang cincin radar Hijau Bayam di belakang dumbbell
    if (pulseProgress > 0.0 && pulseProgress < 1.0) {
      final radius1 = 36.0 + (pulseProgress * 54.0);
      final alpha1 = ((1.0 - pulseProgress) * 0.45).clamp(0.0, 1.0);
      canvas.drawCircle(
        Offset(cx, baseCy),
        radius1,
        Paint()
          ..color = AppColors.spinachGreenLight.withOpacity(alpha1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );

      final delayed = ((pulseProgress - 0.22) / 0.78).clamp(0.0, 1.0);
      if (delayed > 0.0) {
        final radius2 = 30.0 + (delayed * 48.0);
        final alpha2 = ((1.0 - delayed) * 0.30).clamp(0.0, 1.0);
        canvas.drawCircle(
          Offset(cx, baseCy),
          radius2,
          Paint()
            ..color = AppColors.spinachGreen.withOpacity(alpha2)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }

    // 2. Hitung gerakan angkat 1 repetisi (naik mulus lalu turun stabil)
    // sin(pi * t) naik dari 0 -> 1 -> 0
    final double liftWave = sin(liftProgress * pi);
    final double liftOffsetY = -22.0 * liftWave;
    // Sedikit kemiringan dinamis saat mengangkat lalu kembali lurus sempurna
    final double tiltRad = sin(liftProgress * 2 * pi) * 0.085;

    // 3. Bayangan elips di bawah dumbbell (mengecil saat dumbbell terangkat ke atas)
    final double shadowScale = (1.0 - (0.30 * liftWave)) * barProgress.clamp(0.0, 1.0);
    if (shadowScale > 0.01) {
      final shadowRect = Rect.fromCenter(
        center: Offset(cx, size.height * 0.86),
        width: 112 * shadowScale,
        height: 12 * shadowScale,
      );
      canvas.drawOval(
        shadowRect,
        Paint()
          ..color = Colors.black.withOpacity(0.45 * (1.0 - 0.35 * liftWave))
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }

    // 4. Transformasi posisi & kemiringan dumbbell
    canvas.save();
    canvas.translate(cx, baseCy + liftOffsetY);
    canvas.rotate(tiltRad);

    // 4a. Batang pegangan tengah (Barbell Shaft)
    final double fullHalfBar = 54.0;
    final double currentHalfBar = fullHalfBar * barProgress.clamp(0.0, 1.0);

    if (currentHalfBar > 1.0) {
      final shaftRect = RRect.fromRectAndRadius(
        Rect.fromLTRB(-currentHalfBar, -6.5, currentHalfBar, 6.5),
        const Radius.circular(6.5),
      );
      final shaftPaint = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFFF4F4F6),
            Color(0xFFA1A1AA),
            Color(0xFF71717A),
          ],
        ).createShader(shaftRect.outerRect);
      canvas.drawRRect(shaftRect, shaftPaint);

      // Detail grip knurling halus di area pegangan tengah
      if (barProgress > 0.6) {
        final gripPaint = Paint()
          ..color = const Color(0xFF2A2A33).withOpacity(0.55)
          ..strokeWidth = 1.4;
        for (double gx = -16.0; gx <= 16.0; gx += 4.0) {
          canvas.drawLine(Offset(gx, -4.5), Offset(gx, 4.5), gripPaint);
        }
      }

      // LED Indikator Smart Sensor ESP32-S3 menyala di pusat pegangan saat terangkat
      final double ledGlow = (0.35 + 0.65 * liftWave) * barProgress.clamp(0.0, 1.0);
      canvas.drawCircle(
        Offset.zero,
        6.0,
        Paint()
          ..color = AppColors.spinachGreenLight.withOpacity(0.35 * ledGlow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawCircle(
        Offset.zero,
        2.6,
        Paint()..color = AppColors.spinachGreenLight.withOpacity(ledGlow.clamp(0.0, 1.0)),
      );
    }

    // 4b. Pelat Beban Kiri & Kanan (meluncur dari luar ke dalam mengunci ke batang)
    final double p = platesProgress;
    if (p > 0.01) {
      final double slideExtra = (1.0 - p) * 34.0;
      final double plateOpacity = p.clamp(0.0, 1.0);

      final innerPlatePaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.spinachGreenLight.withOpacity(plateOpacity),
            AppColors.spinachGreen.withOpacity(plateOpacity),
          ],
        ).createShader(const Rect.fromLTWH(-66, -34, 132, 68));

      final outerPlatePaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.spinachGreen.withOpacity(plateOpacity),
            AppColors.spinachGreenDark.withOpacity(plateOpacity),
          ],
        ).createShader(const Rect.fromLTWH(-76, -26, 152, 52));

      final borderPaint = Paint()
        ..color = Colors.white.withOpacity(0.16 * plateOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;

      // Pelat Dalam Kiri
      final leftInner = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-40.0 - slideExtra, 0),
          width: 16.0,
          height: 62.0,
        ),
        const Radius.circular(6),
      );
      // Pelat Luar Kiri
      final leftOuter = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-57.0 - slideExtra * 1.3, 0),
          width: 12.0,
          height: 44.0,
        ),
        const Radius.circular(5),
      );

      // Pelat Dalam Kanan
      final rightInner = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(40.0 + slideExtra, 0),
          width: 16.0,
          height: 62.0,
        ),
        const Radius.circular(6),
      );
      // Pelat Luar Kanan
      final rightOuter = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(57.0 + slideExtra * 1.3, 0),
          width: 12.0,
          height: 44.0,
        ),
        const Radius.circular(5),
      );

      for (final plate in [leftOuter, rightOuter]) {
        canvas.drawRRect(plate, outerPlatePaint);
        canvas.drawRRect(plate, borderPaint);
      }
      for (final plate in [leftInner, rightInner]) {
        canvas.drawRRect(plate, innerPlatePaint);
        canvas.drawRRect(plate, borderPaint);
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AnimatedDumbbellPainter oldDelegate) {
    return oldDelegate.barProgress != barProgress ||
        oldDelegate.platesProgress != platesProgress ||
        oldDelegate.liftProgress != liftProgress ||
        oldDelegate.pulseProgress != pulseProgress;
  }
}
