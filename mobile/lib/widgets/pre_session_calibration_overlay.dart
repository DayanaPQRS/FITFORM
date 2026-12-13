import 'package:flutter/material.dart';
import '../services/calibration_service.dart';
import '../theme/app_theme.dart';

class PreSessionCalibrationOverlay extends StatelessWidget {
  final CalibrationService calibration;
  final bool useLiveCamera;
  final VoidCallback? onFlipCamera;
  final VoidCallback? onStartBleStandaloneMode;

  const PreSessionCalibrationOverlay({
    super.key,
    required this.calibration,
    required this.useLiveCamera,
    this.onFlipCamera,
    this.onStartBleStandaloneMode,
  });

  @override
  Widget build(BuildContext context) {
    final step = calibration.step;
    if (step == CalibrationStep.ready) {
      return const SizedBox.shrink();
    }

    return Positioned.fill(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          // Gelapkan sedikit saat tahap koneksi ESP atau countdown agar fokus ke aba-aba
          color: (step == CalibrationStep.connectEsp || step == CalibrationStep.countdown)
              ? Colors.black.withOpacity(0.68)
              : Colors.black.withOpacity(0.18),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              // 1. TOP STEPPER INDICATOR (4 Langkah Persiapan)
              _buildStepperHeader(),

              // Baris tombol flip kamera saat kalibrasi pose
              if (useLiveCamera &&
                  onFlipCamera != null &&
                  (step == CalibrationStep.spreadArms ||
                      step == CalibrationStep.turnRight ||
                      step == CalibrationStep.turnLeft))
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: InkWell(
                      onTap: onFlipCamera,
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.58),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white.withOpacity(0.25)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.flip_camera_ios_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Balik Kamera',
                              style: AppTypography.roboto(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              // 2. BAGIAN TENGAH (ESP Card / Pose Progress Ring / Countdown 3-2-1)
              Expanded(
                child: Center(
                  child: _buildCenterContent(),
                ),
              ),

              // 3. BAGIAN BAWAH: KARTU ABA-ABA LIVE (Khusus tahap kamera pose)
              if (step == CalibrationStep.spreadArms ||
                  step == CalibrationStep.turnRight ||
                  step == CalibrationStep.turnLeft)
                _buildBottomCueCard(),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================
  // 1. STEPPER INDICATOR (ESP32 -> Rentang -> Kanan -> Kiri)
  // ==========================================
  Widget _buildStepperHeader() {
    final steps = const [
      _StepMeta('ESP32', Icons.bluetooth_connected_rounded),
      _StepMeta('Rentang', Icons.accessibility_new_rounded),
      _StepMeta('Kanan', Icons.turn_right_rounded),
      _StepMeta('Kiri', Icons.turn_left_rounded),
    ];

    final activeIdx = calibration.currentStepIndex;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.charcoalSurface.withOpacity(0.92),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.charcoalBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: List.generate(steps.length, (i) {
                final isDone = i < activeIdx;
                final isActive = i == activeIdx;

                return Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: isDone
                              ? AppColors.spinachGreen
                              : isActive
                                  ? AppColors.spinachGreenBg
                                  : AppColors.charcoalElevated,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: (isDone || isActive)
                                ? AppColors.spinachGreenLight
                                : AppColors.charcoalBorder,
                            width: isActive ? 1.6 : 1.0,
                          ),
                        ),
                        child: Icon(
                          isDone ? Icons.check_rounded : steps[i].icon,
                          size: 13,
                          color: isDone
                              ? Colors.white
                              : isActive
                                  ? AppColors.spinachGreenLight
                                  : AppColors.textDim,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        steps[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppTypography.roboto(
                          fontSize: 9.5,
                          fontWeight: isActive || isDone ? FontWeight.bold : FontWeight.w500,
                          color: isActive
                              ? AppColors.textWhite
                              : isDone
                                  ? AppColors.spinachGreenLight
                                  : AppColors.textDim,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ),
          // Tombol Lewati Persiapan (jika ingin langsung latihan)
          if (calibration.step != CalibrationStep.countdown) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: calibration.skipAllCalibration,
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.charcoalElevated,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.charcoalBorder),
                ),
                child: Text(
                  'Lewati',
                  style: AppTypography.roboto(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==========================================
  // 2. KONTEN TENGAH SESUAI TAHAP
  // ==========================================
  Widget _buildCenterContent() {
    switch (calibration.step) {
      case CalibrationStep.connectEsp:
        return _buildEspConnectCard();
      case CalibrationStep.spreadArms:
      case CalibrationStep.turnRight:
      case CalibrationStep.turnLeft:
        return _buildPoseVisualIndicator();
      case CalibrationStep.countdown:
        return _buildCountdownDisplay();
      case CalibrationStep.ready:
        return const SizedBox.shrink();
    }
  }

  // Kartu Tahap 1: Koneksi ESP32-S3 Smart Dumbbell (BLE Asli)
  Widget _buildEspConnectCard() {
    final isScanning = calibration.isScanningEsp;
    final isConnecting = calibration.isConnectingEsp;
    final isBusy = isScanning || isConnecting;
    final isConnected = calibration.isEspConnected;
    final hasError = calibration.bleLastError != null && !isBusy && !isConnected;

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.charcoalSurface.withOpacity(0.95),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isConnected
              ? AppColors.spinachGreenLight
              : hasError
                  ? AppColors.warningRed.withOpacity(0.7)
                  : AppColors.charcoalBorder,
          width: isConnected ? 1.8 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.45),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Label Langkah
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.spinachGreenBg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.spinachGreen.withOpacity(0.45)),
            ),
            child: Text(
              'PERSIAPAN 1 / 4 • PERANGKAT BLE',
              style: AppTypography.roboto(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: AppColors.spinachGreenLight,
                letterSpacing: 0.8,
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Ikon Perangkat / Radar Loading
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: isConnected
                  ? AppColors.spinachGreenBg
                  : hasError
                      ? AppColors.warningRedBg
                      : AppColors.charcoalElevated,
              shape: BoxShape.circle,
              border: Border.all(
                color: isConnected
                    ? AppColors.spinachGreenLight
                    : hasError
                        ? AppColors.warningRed
                        : AppColors.spinachGreen.withOpacity(0.5),
                width: 2,
              ),
            ),
            child: isBusy
                ? const Padding(
                    padding: EdgeInsets.all(18),
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: AppColors.spinachGreenLight,
                    ),
                  )
                : Icon(
                    isConnected
                        ? Icons.check_circle_rounded
                        : hasError
                            ? Icons.bluetooth_disabled_rounded
                            : Icons.bluetooth_searching_rounded,
                    color: hasError ? AppColors.warningRedLight : AppColors.spinachGreenLight,
                    size: 34,
                  ),
          ),
          const SizedBox(height: 14),

          Text(
            calibration.stepTitle,
            textAlign: TextAlign.center,
            style: AppTypography.heading(fontSize: 19),
          ),
          const SizedBox(height: 6),
          Text(
            calibration.liveCue,
            textAlign: TextAlign.center,
            style: AppTypography.roboto(
              fontSize: 12,
              color: hasError ? AppColors.warningRedLight : AppColors.textMuted,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),

          // Info Target Hardware BLE (XIAO ESP32-S3 + GY-BMI160 + Edge Impulse)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.charcoalElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.charcoalBorder),
            ),
            child: Row(
              children: [
                const Icon(Icons.fitness_center_rounded, color: AppColors.spinachGreenLight, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        calibration.espDeviceName,
                        style: AppTypography.roboto(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textWhite,
                        ),
                      ),
                      Text(
                        'XIAO ESP32-S3 • GY-BMI160 • Edge Impulse TinyML',
                        style: AppTypography.roboto(
                          fontSize: 10,
                          color: AppColors.textDim,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: isConnected
                        ? const Color(0xFF4CAF50)
                        : isBusy
                            ? Colors.orangeAccent
                            : AppColors.textDim,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Tombol Pindai & Hubungkan BLE Asli
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              onPressed: (isBusy || isConnected) ? null : calibration.connectEspDevice,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4CAF50),
                disabledBackgroundColor: AppColors.spinachGreenDark.withOpacity(0.5),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: Icon(
                isConnected ? Icons.check_rounded : Icons.bluetooth_connected_rounded,
                size: 18,
              ),
              label: Text(
                isScanning
                    ? 'MEMINDAI PERANGKAT...'
                    : isConnecting
                        ? 'MENGHUBUNGKAN...'
                        : isConnected
                            ? 'TERHUBUNG!'
                            : 'PINDAI & HUBUNGKAN BLE',
                style: AppTypography.bebasNeue(
                  fontSize: 17,
                  color: Colors.white,
                  letterSpacing: 1.2,
                ),
              ),
            ),
          ),

          if (!isConnected) ...[
            const SizedBox(height: 8),
            if (onStartBleStandaloneMode != null)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onStartBleStandaloneMode,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.spinachGreenLight,
                    side: BorderSide(color: AppColors.spinachGreen.withOpacity(0.5)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.sensors_rounded, size: 16),
                  label: Text(
                    'Mode Uji Alat Mandiri (Tanpa Kamera)',
                    style: AppTypography.roboto(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppColors.spinachGreenLight,
                    ),
                  ),
                ),
              ),
            TextButton(
              onPressed: calibration.continueCameraOnlyWithoutEsp,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textMuted,
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
              ),
              child: Text(
                'Lanjut Tanpa Dumbbell (Kamera MediaPipe Saja)',
                style: AppTypography.roboto(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // Indikator Visual di Tengah Layar Kamera Saat Kalibrasi Pose (T-Pose / Kanan / Kiri)
  Widget _buildPoseVisualIndicator() {
    final progress = calibration.holdProgress;
    final isMatched = calibration.isPoseMatched;
    final isSuccess = calibration.stepSuccessFlash;

    IconData guideIcon;
    switch (calibration.step) {
      case CalibrationStep.spreadArms:
        guideIcon = Icons.accessibility_new_rounded;
        break;
      case CalibrationStep.turnRight:
        guideIcon = Icons.arrow_forward_rounded;
        break;
      case CalibrationStep.turnLeft:
        guideIcon = Icons.arrow_back_rounded;
        break;
      default:
        guideIcon = Icons.check_rounded;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Badge status titik MediaPipe (real-time)
        if (useLiveCamera)
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.65),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: calibration.detectedLandmarksCount >= 12
                    ? AppColors.spinachGreen.withOpacity(0.7)
                    : AppColors.charcoalBorder,
              ),
            ),
            child: Text(
              'MediaPipe Pose: ${calibration.detectedLandmarksCount}/33 titik aktif',
              style: AppTypography.roboto(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: calibration.detectedLandmarksCount >= 12
                    ? AppColors.spinachGreenLight
                    : AppColors.textMuted,
              ),
            ),
          ),

        // Cincin Progress Tahan di Tengah (terlihat jelas dari jarak 2 meter)
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: isSuccess ? 104 : 92,
          height: isSuccess ? 104 : 92,
          decoration: BoxDecoration(
            color: isSuccess
                ? AppColors.spinachGreen.withOpacity(0.88)
                : Colors.black.withOpacity(isMatched ? 0.55 : 0.38),
            shape: BoxShape.circle,
            border: Border.all(
              color: isMatched || isSuccess
                  ? AppColors.spinachGreenLight
                  : Colors.white.withOpacity(0.28),
              width: isMatched || isSuccess ? 2.5 : 1.5,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 82,
                height: 82,
                child: CircularProgressIndicator(
                  value: isSuccess ? 1.0 : progress,
                  strokeWidth: 5,
                  backgroundColor: Colors.white.withOpacity(0.15),
                  valueColor: const AlwaysStoppedAnimation<Color>(AppColors.spinachGreenLight),
                ),
              ),
              Icon(
                isSuccess ? Icons.check_rounded : guideIcon,
                size: isSuccess ? 46 : 38,
                color: isSuccess
                    ? Colors.white
                    : isMatched
                        ? AppColors.spinachGreenLight
                        : Colors.white.withOpacity(0.9),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // Kartu Aba-Aba Bawah Saat Tahap Pose (Rentangkan Tangan / Hadap Kanan / Hadap Kiri)
  Widget _buildBottomCueCard() {
    final stepNum = calibration.currentStepIndex + 1;
    final progressPct = (calibration.holdProgress * 100).clamp(0, 100).toInt();
    final isMatched = calibration.isPoseMatched;
    final isSuccess = calibration.stepSuccessFlash;
    final isReversedWarning = calibration.liveCue.toLowerCase().contains('terbalik');

    final borderColor = isSuccess || isMatched
        ? AppColors.spinachGreenLight
        : isReversedWarning
            ? AppColors.warningRed
            : AppColors.charcoalBorder;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.charcoalSurface.withOpacity(0.94),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'ABA-ABA $stepNum / 4',
                style: AppTypography.roboto(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: AppColors.spinachGreenLight,
                  letterSpacing: 1.0,
                ),
              ),
              Text(
                '$progressPct%',
                style: AppTypography.bebasNeue(
                  fontSize: 20,
                  color: isMatched || isSuccess
                      ? AppColors.spinachGreenLight
                      : AppColors.textMuted,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            calibration.stepTitle,
            style: AppTypography.heading(fontSize: 18),
          ),
          const SizedBox(height: 4),
          Text(
            calibration.liveCue,
            style: AppTypography.roboto(
              fontSize: 12,
              fontWeight: isMatched || isReversedWarning ? FontWeight.w600 : FontWeight.normal,
              color: isReversedWarning
                  ? AppColors.warningRedLight
                  : isMatched || isSuccess
                      ? AppColors.spinachGreenLight
                      : AppColors.textMuted,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),

          // Progress Bar Tahan Horizontal
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: isSuccess ? 1.0 : calibration.holdProgress,
              minHeight: 7,
              backgroundColor: AppColors.charcoalElevated,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.spinachGreenLight),
            ),
          ),

          const SizedBox(height: 10),

          // Baris bawah: info + tombol simulasi manual opsional
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  useLiveCamera
                      ? 'Deteksi otomatis via MediaPipe Pose'
                      : 'Mode Simulator aktif — klik konfirmasi di kanan',
                  style: AppTypography.roboto(
                    fontSize: 10,
                    color: AppColors.textDim,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: calibration.simulatePassCurrentStep,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppColors.charcoalElevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.spinachGreen.withOpacity(0.5)),
                  ),
                  child: Text(
                    'Konfirmasi Langkah →',
                    style: AppTypography.roboto(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppColors.spinachGreenLight,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Tahap 5: Aba-Aba Hitung Mundur 3 - 2 - 1 - MULAI!
  Widget _buildCountdownDisplay() {
    final val = calibration.countdownValue;
    final isGo = val <= 0;
    final label = isGo ? 'MULAI!' : '$val';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.spinachGreenBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.spinachGreenLight),
          ),
          child: Text(
            'SEMUA KALIBRASI SELESAI',
            style: AppTypography.roboto(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: AppColors.spinachGreenLight,
              letterSpacing: 1.0,
            ),
          ),
        ),
        const SizedBox(height: 20),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: Container(
            key: ValueKey(label),
            width: isGo ? 190 : 150,
            height: 150,
            decoration: BoxDecoration(
              color: isGo
                  ? AppColors.spinachGreen
                  : AppColors.charcoalSurface.withOpacity(0.92),
              shape: isGo ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: isGo ? BorderRadius.circular(28) : null,
              border: Border.all(color: AppColors.spinachGreenLight, width: 3),
              boxShadow: [
                BoxShadow(
                  color: AppColors.spinachGreen.withOpacity(0.45),
                  blurRadius: 28,
                  spreadRadius: 2,
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              style: AppTypography.bebasNeue(
                fontSize: isGo ? 64 : 96,
                color: Colors.white,
                letterSpacing: isGo ? 3.0 : 1.0,
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          calibration.liveCue,
          textAlign: TextAlign.center,
          style: AppTypography.heading(fontSize: 16, color: AppColors.textWhite),
        ),
      ],
    );
  }
}

class _StepMeta {
  final String label;
  final IconData icon;
  const _StepMeta(this.label, this.icon);
}
