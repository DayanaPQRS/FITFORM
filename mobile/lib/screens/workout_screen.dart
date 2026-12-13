import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/exercise_model.dart';
import '../models/user_model.dart';
import '../services/ble_dumbbell_service.dart';
import '../services/calibration_service.dart';
import '../services/pose_detector_service.dart';
import '../services/workout_controller.dart';
import '../services/workout_engine.dart';
import '../theme/app_theme.dart';
import '../widgets/camera_pose_view.dart';
import '../widgets/pre_session_calibration_overlay.dart';
import 'workout_summary_screen.dart';

class WorkoutScreen extends StatefulWidget {
  final ExerciseModel exercise;
  final UserModel? user;
  final int? targetReps;

  const WorkoutScreen({
    super.key,
    required this.exercise,
    this.user,
    this.targetReps,
  });

  @override
  State<WorkoutScreen> createState() => _WorkoutScreenState();
}

class _WorkoutScreenState extends State<WorkoutScreen> {
  static const Color _darkBg = Color(0xFF121212);
  static const Color _validGreen = Color(0xFF4CAF50);
  static const Color _brightErrorRed = Color(0xFFFF1744);

  late BleDumbbellService _bleService;
  late WorkoutController _controller;
  late CalibrationService _calibration;
  final GlobalKey<CameraPoseViewState> _cameraKey = GlobalKey<CameraPoseViewState>();

  bool _useLiveCamera = true; // true = Fusi Ganda / Kamera AI, false = Mode Uji Alat Mandiri (BLE)
  bool _showSimulatorControls = false;
  bool _isFinishing = false;

  bool get _isCalibrating => _calibration.step != CalibrationStep.ready;

  @override
  void initState() {
    super.initState();
    _bleService = BleDumbbellService();
    _controller = WorkoutController(
      exercise: widget.exercise,
      user: widget.user,
      targetReps: widget.targetReps,
      onTargetRepsReached: _handleTargetReached,
      bleService: _bleService,
      initialCameraActive: _useLiveCamera,
    );
    _controller.addListener(_onControllerUpdate);

    // Fase Persiapan & Kalibrasi Pra-Sesi (BLE FITFORM-Dumbbell -> Rentang -> Kanan -> Kiri -> 3-2-1)
    _calibration = CalibrationService(
      bleService: _bleService,
      onCalibrationComplete: _onCalibrationComplete,
    );
    _calibration.addListener(_onCalibrationUpdate);
  }

  void _onControllerUpdate() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onCalibrationUpdate() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onCalibrationComplete() {
    if (!mounted) return;
    _cameraKey.currentState?.resetPoseState();
    _controller.setCameraPoseActive(_useLiveCamera);
    _controller.start();
  }

  /// Masuk langsung ke Mode Uji Alat Mandiri (tanpa kamera pose) dan mulai scan BLE jika belum terhubung
  void _enterBleStandaloneMode() {
    setState(() {
      _useLiveCamera = false;
    });
    _controller.setCameraPoseActive(false);
    _calibration.skipAllCalibration();
    if (!_bleService.isConnected && !_bleService.isScanning && !_bleService.isConnecting) {
      _bleService.scanAndConnect();
    }
  }

  void _toggleCameraMode(bool enableCamera) {
    if (_useLiveCamera == enableCamera) return;
    setState(() {
      _useLiveCamera = enableCamera;
    });
    _controller.setCameraPoseActive(enableCamera);
  }

  void _onPoseEvaluated(PoseEvaluationResult result) {
    // Selama fase persiapan, arahkan frame pose ke mesin kalibrasi
    if (_isCalibrating) {
      _calibration.evaluatePose(result.pose);
      return;
    }

    // Setelah sesi aktif, kirim ke WorkoutController (Fusi Ganda atau Kamera Mandiri)
    _controller.processCameraPose(result);
  }

  @override
  void dispose() {
    _calibration.removeListener(_onCalibrationUpdate);
    _calibration.dispose();
    _controller.removeListener(_onControllerUpdate);
    _controller.dispose();
    _bleService.disconnect();
    _bleService.dispose();
    super.dispose();
  }

  String _formatTimer(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _handleTargetReached() async {
    if (_isFinishing || !mounted) return;
    _isFinishing = true;

    try {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.click);
    } catch (_) {}

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.spinachGreenDark,
        duration: const Duration(milliseconds: 1400),
        content: Row(
          children: [
            const Icon(Icons.emoji_events_rounded, color: AppColors.spinachGreenLight),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Target ${widget.targetReps} repetisi sah tercapai! Menyimpan ringkasan sesi...',
                style: AppTypography.roboto(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    _controller.stop();
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => WorkoutSummaryScreen(engine: _controller),
      ),
    );
  }

  Future<void> _handleFinishWorkout() async {
    if (_isFinishing) return;
    _isFinishing = true;
    _controller.stop();
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => WorkoutSummaryScreen(engine: _controller),
      ),
    );
  }

  Future<void> _showBleConnectionSheet() async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.charcoalSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return AnimatedBuilder(
          animation: _bleService,
          builder: (_, __) {
            final status = _bleService.status;
            final isConnected = status == BleConnectionStatus.connected;
            final isBusy = status == BleConnectionStatus.scanning ||
                status == BleConnectionStatus.connecting;

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.charcoalBorder,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: isConnected
                              ? _validGreen.withOpacity(0.16)
                              : AppColors.charcoalElevated,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isConnected ? _validGreen : AppColors.charcoalBorder,
                          ),
                        ),
                        child: Icon(
                          isConnected
                              ? Icons.bluetooth_connected_rounded
                              : Icons.bluetooth_searching_rounded,
                          color: isConnected ? _validGreen : AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              BleDumbbellService.targetDeviceName,
                              style: AppTypography.heading(fontSize: 17),
                            ),
                            Text(
                              _bleService.statusMessage,
                              style: AppTypography.roboto(
                                fontSize: 12,
                                color: isConnected ? _validGreen : AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.charcoalElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.charcoalBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TELEMETRI EDGE IMPULSE LIVE',
                          style: AppTypography.roboto(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textDim,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _controller.edgeImpulseBadgeText,
                          style: AppTypography.roboto(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: _controller.isBleValid ? _validGreen : _brightErrorRed,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Anomali: ${_controller.bleAnomaly.toStringAsFixed(2)} • BLE Reps: ${_controller.bleValidReps} sah / ${_controller.bleInvalidReps} salah',
                          style: AppTypography.roboto(
                            fontSize: 11,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_bleService.lastError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _bleService.lastError!,
                      style: AppTypography.roboto(
                        fontSize: 11,
                        color: AppColors.warningRedLight,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (isConnected)
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              await _controller.disconnectBle();
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.warningRedLight,
                              side: const BorderSide(color: AppColors.warningRed),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            icon: const Icon(Icons.bluetooth_disabled_rounded, size: 18),
                            label: Text(
                              'PUTUSKAN',
                              style: AppTypography.bebasNeue(
                                fontSize: 16,
                                color: AppColors.warningRedLight,
                              ),
                            ),
                          ),
                        )
                      else
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: isBusy ? null : _controller.scanAndConnectBle,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _validGreen,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            icon: isBusy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.bluetooth_searching_rounded, size: 18),
                            label: Text(
                              isBusy ? 'MEMINDAI / MENYAMBUNG...' : 'PINDAI & HUBUNGKAN',
                              style: AppTypography.bebasNeue(
                                fontSize: 16,
                                color: Colors.white,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<bool> _onWillPop() async {
    // Jika masih dalam fase persiapan sebelum sesi dimulai, boleh langsung kembali
    if (_isCalibrating) {
      return true;
    }

    final shouldLeave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.charcoalSurface,
        title: Text(
          'HENTIKAN LATIHAN?',
          style: AppTypography.bebasNeue(fontSize: 22, color: AppColors.textWhite),
        ),
        content: Text(
          'Apakah Anda yakin ingin menghentikan sesi latihan ini sekarang?',
          style: AppTypography.roboto(color: AppColors.textMuted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'LANJUTKAN',
              style: AppTypography.roboto(
                color: AppColors.spinachGreenLight,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.warningRed,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              'AKHIRI',
              style: AppTypography.roboto(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );

    return shouldLeave ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final isAnomaly = _controller.formStatus == FormStatus.anomaly;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final shouldLeave = await _onWillPop();
        if (shouldLeave && mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: _darkBg,
        body: SafeArea(
          child: Column(
            children: [
              // ==========================================
              // 1. TOP HEADER (Nama Latihan, Tombol BLE FITFORM-Dumbbell, Timer)
              // ==========================================
              _buildTopHeader(),

              // ==========================================
              // 2. CENTER STAGE (Kamera Fusi Ganda ATAU Lingkaran Repetisi Uji Alat Mandiri)
              // ==========================================
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Stack(
                    children: [
                      // Viewfinder: Kamera MediaPipe (Fusi Ganda) atau Lingkaran Utama Mode Uji Alat Mandiri
                      Positioned.fill(
                        child: _useLiveCamera
                            ? CameraPoseView(
                                key: _cameraKey,
                                minElbowTarget: widget.exercise.minElbowAngle,
                                maxElbowTarget: widget.exercise.maxElbowAngle,
                                maxTorsoSwayThreshold: _controller.effectiveMaxTorsoSway,
                                isCalibrating: _isCalibrating,
                                onPoseEvaluated: _onPoseEvaluated,
                              )
                            : _buildBleStandaloneCenterStage(isAnomaly),
                      ),

                      // OVERLAY PERSIAPAN & KALIBRASI PRA-SESI
                      if (_isCalibrating)
                        PreSessionCalibrationOverlay(
                          calibration: _calibration,
                          useLiveCamera: _useLiveCamera,
                          onFlipCamera: () => _cameraKey.currentState?.switchCamera(),
                          onStartBleStandaloneMode: _enterBleStandaloneMode,
                        ),

                      // Overlay Telemetri Sudut Real-time (HUD) - saat kamera aktif & sesi berjalan
                      if (!_isCalibrating && _useLiveCamera)
                        Positioned(
                          top: 14,
                          left: 14,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.68),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.white.withOpacity(0.18)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.rotate_right_rounded, size: 14, color: _validGreen),
                                    const SizedBox(width: 4),
                                    Text(
                                      'SUDUT SIKU: ${_controller.currentElbowAngle.toStringAsFixed(0)}°',
                                      style: AppTypography.roboto(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textWhite,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.straighten_rounded,
                                      size: 14,
                                      color: isAnomaly ? _brightErrorRed : AppColors.textMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'AYUNAN BADAN: ${_controller.currentTorsoSwayAngle.toStringAsFixed(1)}° (≤${_controller.effectiveMaxTorsoSway.toInt()}°)',
                                      style: AppTypography.roboto(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: isAnomaly ? _brightErrorRed : AppColors.textDim,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.speed_rounded,
                                      size: 13,
                                      color: AppColors.spinachGreenLight,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      _controller.ageProfile.tempoShort.toUpperCase(),
                                      style: AppTypography.roboto(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),

                      // Live Corrective Feedback Banner (Roboto) - saat sesi aktif
                      if (!_isCalibrating)
                        Positioned(
                          bottom: 14,
                          left: 14,
                          right: 14,
                          child: _buildCorrectiveFeedbackBanner(isAnomaly),
                        ),
                    ],
                  ),
                ),
              ),

              // ==========================================
              // 3. METRICS PANEL & BADGE EDGE IMPULSE REAL-TIME
              // ==========================================
              if (!_isCalibrating) _buildMetricCardsRow(),

              // ==========================================
              // 4. MODE SWITCHER, SIMULATOR OPSIONAL & WORKOUT CONTROLS
              // ==========================================
              _isCalibrating ? _buildCalibrationBottomBar() : _buildControlsBar(),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================
  // 1. TOP HEADER DENGAN INDIKATOR & TOMBOL BLE
  // ==========================================
  Widget _buildTopHeader() {
    final bleStatus = _controller.bleConnectionStatus;
    final bool isConnected = bleStatus == BleConnectionStatus.connected;
    final bool isBusy = bleStatus == BleConnectionStatus.scanning ||
        bleStatus == BleConnectionStatus.connecting;

    final Color bleColor = isConnected
        ? _validGreen
        : isBusy
            ? Colors.orangeAccent
            : AppColors.textMuted;

    final String bleBadgeLabel = isConnected
        ? BleDumbbellService.targetDeviceName
        : bleStatus == BleConnectionStatus.scanning
            ? 'Memindai...'
            : bleStatus == BleConnectionStatus.connecting
                ? 'Menyambung...'
                : 'Hubungkan BLE';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: const BoxDecoration(
        color: AppColors.charcoalSurface,
        border: Border(bottom: BorderSide(color: AppColors.charcoalBorder)),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_new, color: AppColors.textWhite, size: 19),
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(),
            onPressed: () async {
              if (await _onWillPop() && mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.exercise.name,
                  style: AppTypography.heading(fontSize: 16),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                // Tombol Interaktif Status Koneksi BLE (Pindai / Sambungkan Ulang)
                InkWell(
                  onTap: () {
                    if (isConnected) {
                      _showBleConnectionSheet();
                    } else if (!isBusy) {
                      _controller.scanAndConnectBle();
                    } else {
                      _showBleConnectionSheet();
                    }
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isBusy)
                        const SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: Colors.orangeAccent,
                          ),
                        )
                      else
                        Icon(
                          isConnected
                              ? Icons.bluetooth_connected_rounded
                              : Icons.bluetooth_searching_rounded,
                          size: 13,
                          color: bleColor,
                        ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          bleBadgeLabel,
                          style: AppTypography.roboto(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: bleColor,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        isConnected ? Icons.tune_rounded : Icons.refresh_rounded,
                        size: 12,
                        color: bleColor.withOpacity(0.8),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Tombol Quick BLE Scan/Status di AppBar
          InkWell(
            onTap: _showBleConnectionSheet,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: isConnected
                    ? _validGreen.withOpacity(0.16)
                    : AppColors.charcoalElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isConnected ? _validGreen : AppColors.charcoalBorder,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: bleColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'BLE',
                    style: AppTypography.roboto(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: isConnected ? _validGreen : AppColors.textMuted,
                      letterSpacing: 0.6,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 8),

          // Badge PERSIAPAN saat kalibrasi, atau Timer Sesi Latihan (Bebas Neue)
          if (_isCalibrating)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.spinachGreenBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.spinachGreen.withOpacity(0.55)),
              ),
              child: Text(
                'PERSIAPAN',
                style: AppTypography.bebasNeue(
                  fontSize: 17,
                  color: AppColors.spinachGreenLight,
                  letterSpacing: 1.2,
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.charcoalElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.charcoalBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.timer_outlined, size: 16, color: _validGreen),
                  const SizedBox(width: 4),
                  Text(
                    _formatTimer(_controller.durationSeconds),
                    style: AppTypography.bebasNeue(
                      fontSize: 20,
                      color: AppColors.textWhite,
                      letterSpacing: 1.2,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ==========================================
  // 2. CENTER STAGE MODE UJI ALAT MANDIRI (LINGKARAN REPETISI + BADGE EDGE IMPULSE)
  // ==========================================
  Widget _buildBleStandaloneCenterStage(bool isAnomaly) {
    final bool isConnected = _controller.isBleConnected;
    final bool isIdle = _controller.bleLabel.toLowerCase() == 'bicep_curl_diam';

    final Color ringColor = !isConnected
        ? AppColors.charcoalBorder
        : isAnomaly
            ? _brightErrorRed
            : isIdle
                ? AppColors.spinachGreen.withOpacity(0.75)
                : _validGreen;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF18181D),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isAnomaly ? _brightErrorRed.withOpacity(0.65) : AppColors.charcoalBorder,
          width: 1.5,
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 76),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Chip Mode Uji Alat Mandiri
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: isConnected
                      ? _validGreen.withOpacity(0.14)
                      : AppColors.charcoalElevated,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isConnected ? _validGreen.withOpacity(0.5) : AppColors.charcoalBorder,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.sensors_rounded,
                      size: 14,
                      color: isConnected ? _validGreen : AppColors.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _controller.activeProcessingModeLabel,
                      style: AppTypography.roboto(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: isConnected ? _validGreen : AppColors.textMuted,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // LINGKARAN REPETISI UTAMA (BEBAS NEUE) + PROGRESS TARGET
              SizedBox(
                width: 196,
                height: 196,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 240),
                      width: 188,
                      height: 188,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _darkBg,
                        border: Border.all(
                          color: _controller.hasTargetReps
                              ? ringColor.withOpacity(0.28)
                              : ringColor,
                          width: 5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: ringColor.withOpacity(isConnected ? 0.35 : 0.12),
                            blurRadius: 26,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                    ),
                    if (_controller.hasTargetReps)
                      SizedBox(
                        width: 188,
                        height: 188,
                        child: CircularProgressIndicator(
                          value: _controller.targetProgress,
                          strokeWidth: 5.5,
                          backgroundColor: Colors.transparent,
                          valueColor: AlwaysStoppedAnimation<Color>(ringColor),
                        ),
                      ),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          _controller.hasTargetReps
                              ? 'TARGET ${_controller.targetReps} REPS'
                              : 'REPETISI SAH',
                          style: AppTypography.roboto(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textMuted,
                            letterSpacing: 1.3,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              '${_controller.validReps}',
                              style: AppTypography.bebasNeue(
                                fontSize: 74,
                                color: isAnomaly ? _brightErrorRed : _validGreen,
                                letterSpacing: 1.5,
                              ),
                            ),
                            if (_controller.hasTargetReps)
                              Text(
                                '/${_controller.targetReps}',
                                style: AppTypography.bebasNeue(
                                  fontSize: 28,
                                  color: AppColors.textDim,
                                ),
                              ),
                          ],
                        ),
                        Text(
                          '${_controller.ageProfile.tempoShort} • Anomali: ${_controller.anomalyReps}',
                          style: AppTypography.roboto(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: _controller.anomalyReps > 0
                                ? _brightErrorRed
                                : AppColors.textDim,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // BADGE STATUS KLASIFIKASI EDGE IMPULSE REAL-TIME DI BAWAH LINGKARAN
              _buildEdgeImpulseBadge(),

              if (!isConnected) ...[
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: _controller.bleConnectionStatus == BleConnectionStatus.scanning ||
                          _controller.bleConnectionStatus == BleConnectionStatus.connecting
                      ? null
                      : _controller.scanAndConnectBle,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _validGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    elevation: 0,
                  ),
                  icon: const Icon(Icons.bluetooth_searching_rounded, size: 18),
                  label: Text(
                    'HUBUNGKAN ${BleDumbbellService.targetDeviceName}',
                    style: AppTypography.bebasNeue(
                      fontSize: 15,
                      color: Colors.white,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Badge kecil status klasifikasi Edge Impulse real-time: `IMU: bicep_curl_benar (94%)`
  Widget _buildEdgeImpulseBadge() {
    final bool isConnected = _controller.isBleConnected;
    final bool isValid = _controller.isBleValid;
    final bool isIdle = _controller.bleLabel.toLowerCase() == 'bicep_curl_diam';

    final Color accentColor = !isConnected
        ? AppColors.textMuted
        : (!isValid && !isIdle)
            ? _brightErrorRed
            : _validGreen;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isConnected ? accentColor.withOpacity(0.14) : AppColors.charcoalElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isConnected ? accentColor.withOpacity(0.6) : AppColors.charcoalBorder,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isConnected
                ? ((!isValid && !isIdle) ? Icons.warning_rounded : Icons.memory_rounded)
                : Icons.bluetooth_disabled_rounded,
            size: 14,
            color: accentColor,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              _controller.edgeImpulseBadgeText,
              style: AppTypography.roboto(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: accentColor,
                letterSpacing: 0.3,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isConnected && _controller.hasReceivedBlePayload && _controller.bleAnomaly > 0.0) ...[
            const SizedBox(width: 8),
            Text(
              '• Anom ${_controller.bleAnomaly.toStringAsFixed(2)}',
              style: AppTypography.roboto(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: AppColors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCorrectiveFeedbackBanner(bool isAnomaly) {
    final bool isNeutral = _controller.formStatus == FormStatus.neutral;
    final Color bgColor = isAnomaly
        ? _brightErrorRed.withOpacity(0.20)
        : isNeutral
            ? AppColors.charcoalSurface.withOpacity(0.92)
            : _validGreen.withOpacity(0.20);
    final Color borderColor = isAnomaly
        ? _brightErrorRed
        : isNeutral
            ? AppColors.charcoalBorder
            : _validGreen;
    final Color iconColor = isAnomaly
        ? _brightErrorRed
        : isNeutral
            ? AppColors.textMuted
            : _validGreen;
    final Color textColor = isAnomaly ? const Color(0xFFFF8A80) : AppColors.textWhite;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: 1.6),
        boxShadow: [
          BoxShadow(
            color: borderColor.withOpacity(0.22),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(
            isAnomaly
                ? Icons.warning_amber_rounded
                : isNeutral
                    ? Icons.sensors_rounded
                    : Icons.check_circle_rounded,
            color: iconColor,
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _controller.feedbackMessage,
              style: AppTypography.roboto(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: textColor,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // 3. PANEL METRIK + BADGE EDGE IMPULSE (SAAT MODE KAMERA AKTIF)
  // ==========================================
  Widget _buildMetricCardsRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              // Kartu Repetisi Sah (Hijau #4CAF50)
              Expanded(
                flex: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppColors.charcoalSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _validGreen.withOpacity(0.65), width: 1.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        _controller.hasTargetReps
                            ? 'TARGET ${_controller.targetReps} REPS'
                            : 'REPETISI SAH',
                        style: AppTypography.roboto(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: _validGreen,
                          letterSpacing: 0.8,
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            '${_controller.validReps}',
                            style: AppTypography.bebasNeue(
                              fontSize: 44,
                              color: _validGreen,
                              letterSpacing: 1.0,
                            ),
                          ),
                          if (_controller.hasTargetReps)
                            Text(
                              ' / ${_controller.targetReps}',
                              style: AppTypography.bebasNeue(
                                fontSize: 22,
                                color: AppColors.textMuted,
                              ),
                            ),
                        ],
                      ),
                      if (_controller.hasTargetReps) ...[
                        const SizedBox(height: 3),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: _controller.targetProgress,
                            minHeight: 4,
                            backgroundColor: AppColors.charcoalElevated,
                            valueColor: const AlwaysStoppedAnimation<Color>(_validGreen),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 10),

              // Kartu Anomali (Merah Menyala)
              Expanded(
                flex: 3,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppColors.charcoalSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _brightErrorRed.withOpacity(0.65), width: 1.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'ANOMALI',
                        style: AppTypography.roboto(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: _brightErrorRed,
                          letterSpacing: 0.8,
                        ),
                      ),
                      Text(
                        '${_controller.anomalyReps}',
                        style: AppTypography.bebasNeue(
                          fontSize: 44,
                          color: _brightErrorRed,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 10),

              // Kartu Akurasi Form & Kalori
              Expanded(
                flex: 3,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                  decoration: BoxDecoration(
                    color: AppColors.charcoalSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.charcoalBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'AKURASI',
                        style: AppTypography.roboto(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textMuted,
                          letterSpacing: 0.8,
                        ),
                      ),
                      Text(
                        '${_controller.formAccuracyPercentage.toStringAsFixed(0)}%',
                        style: AppTypography.bebasNeue(
                          fontSize: 30,
                          color: AppColors.textWhite,
                        ),
                      ),
                      Text(
                        '${_controller.caloriesBurned.toStringAsFixed(0)} kcal',
                        style: AppTypography.roboto(
                          fontSize: 10,
                          color: AppColors.textDim,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Tampilkan Badge Klasifikasi Edge Impulse real-time tepat di bawah repetisi utama saat kamera aktif
          if (_useLiveCamera) ...[
            const SizedBox(height: 8),
            Center(child: _buildEdgeImpulseBadge()),
          ],
        ],
      ),
    );
  }

  Widget _buildCalibrationBottomBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: AppColors.charcoalSurface,
        border: Border(top: BorderSide(color: AppColors.charcoalBorder)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                _useLiveCamera ? Icons.videocam_rounded : Icons.sensors_rounded,
                size: 16,
                color: _validGreen,
              ),
              const SizedBox(width: 6),
              Text(
                _useLiveCamera ? 'PERSIAPAN FUSI AIoT' : 'MODE UJI ALAT MANDIRI',
                style: AppTypography.roboto(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: _validGreen,
                  letterSpacing: 0.7,
                ),
              ),
            ],
          ),
          InkWell(
            onTap: _enterBleStandaloneMode,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.charcoalElevated,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.charcoalBorder),
              ),
              child: Text(
                'Uji Alat Mandiri (BLE)',
                style: AppTypography.roboto(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textWhite,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // 4. BOTTOM CONTROLS (MODE SWITCHER, SIMULATOR OPSIONAL SAAT BLE OFFLINE, JEDA & SELESAI)
  // ==========================================
  Widget _buildControlsBar() {
    final bool isBleConnected = _controller.isBleConnected;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: AppColors.charcoalSurface,
        border: Border(top: BorderSide(color: AppColors.charcoalBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Baris Pemilih Mode: Kamera AI (Fusi Ganda) vs Uji Alat Mandiri (BLE Saja)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(
                      _useLiveCamera ? Icons.videocam_rounded : Icons.sensors_rounded,
                      size: 15,
                      color: isBleConnected || _useLiveCamera ? _validGreen : AppColors.textDim,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        _controller.activeProcessingModeLabel,
                        style: AppTypography.roboto(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: isBleConnected || _useLiveCamera ? _validGreen : AppColors.textDim,
                          letterSpacing: 0.7,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () => _toggleCameraMode(!_useLiveCamera),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppColors.charcoalElevated,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.charcoalBorder),
                  ),
                  child: Text(
                    _useLiveCamera ? 'Matikan Kamera (Uji BLE)' : 'Aktifkan Kamera (Fusi)',
                    style: AppTypography.roboto(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textWhite,
                    ),
                  ),
                ),
              ),
            ],
          ),

          // Tombol Simulasi Lama: HANYA tampil sebagai panel opsional/tersembunyi saat BLE BELUM terhubung
          if (!isBleConnected) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'SIMULATOR OPSIONAL (BLE OFFLINE)',
                  style: AppTypography.roboto(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textDim,
                    letterSpacing: 0.6,
                  ),
                ),
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _showSimulatorControls = !_showSimulatorControls;
                    });
                  },
                  child: Text(
                    _showSimulatorControls ? 'SEMBUNYIKAN ▲' : 'BUKA SIMULATOR ▼',
                    style: AppTypography.roboto(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),

            if (_showSimulatorControls) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _controller.simulateValidRepetition(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _validGreen,
                        side: const BorderSide(color: _validGreen),
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: Text(
                        '+ REP SAH',
                        style: AppTypography.bebasNeue(fontSize: 15, color: _validGreen),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _controller.simulateAnomalyBodySway(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _brightErrorRed,
                        side: const BorderSide(color: _brightErrorRed),
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: Text(
                        'ANOMALI: SWAY',
                        style: AppTypography.bebasNeue(fontSize: 15, color: _brightErrorRed),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _controller.simulateAnomalyIncompleteROM(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orangeAccent,
                        side: const BorderSide(color: Colors.orangeAccent),
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: Text(
                        'ANOMALI: ROM',
                        style: AppTypography.bebasNeue(fontSize: 15, color: Colors.orangeAccent),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],

          const SizedBox(height: 10),

          // Tombol Utama: Jeda & Selesai Latihan (Kirim ke Backend Laravel via WorkoutSummaryScreen)
          Row(
            children: [
              Expanded(
                flex: 1,
                child: OutlinedButton.icon(
                  onPressed: () {
                    if (_controller.state == WorkoutState.active) {
                      _controller.pause();
                    } else if (_controller.state == WorkoutState.paused) {
                      _controller.resume();
                    }
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textWhite,
                    side: const BorderSide(color: AppColors.charcoalBorder),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: Icon(
                    _controller.state == WorkoutState.paused ? Icons.play_arrow : Icons.pause,
                    size: 20,
                  ),
                  label: Text(
                    _controller.state == WorkoutState.paused ? 'LANJUT' : 'JEDA',
                    style: AppTypography.bebasNeue(fontSize: 16, letterSpacing: 1.0),
                  ),
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  onPressed: _handleFinishWorkout,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _validGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    elevation: 0,
                  ),
                  icon: const Icon(Icons.check_circle_outline, size: 22),
                  label: Text(
                    'SELESAI LATIHAN',
                    style: AppTypography.bebasNeue(fontSize: 18, letterSpacing: 1.5),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
