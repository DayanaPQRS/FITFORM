import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'ble_dumbbell_service.dart';

enum CalibrationStep {
  connectEsp,
  spreadArms,
  turnRight,
  turnLeft,
  countdown,
  ready,
}

class CalibrationService extends ChangeNotifier {
  final BleDumbbellService bleService;

  CalibrationStep _step = CalibrationStep.connectEsp;
  CalibrationStep get step => _step;

  // Status Koneksi ESP32-S3 (Langsung dari BleDumbbellService)
  bool get isScanningEsp => bleService.isScanning;
  bool get isConnectingEsp => bleService.isConnecting;
  bool get isEspConnected => bleService.isConnected;
  BleConnectionStatus get bleStatus => bleService.status;
  String? get bleLastError => bleService.lastError;

  bool _espSkippedCameraOnly = false;
  bool get espSkippedCameraOnly => _espSkippedCameraOnly;

  String get espDeviceName => BleDumbbellService.targetDeviceName;

  // Progress Kalibrasi Pose (0.0 .. 1.0)
  double _holdProgress = 0.0;
  double get holdProgress => _holdProgress;

  bool _isPoseMatched = false;
  bool get isPoseMatched => _isPoseMatched;

  bool _stepSuccessFlash = false;
  bool get stepSuccessFlash => _stepSuccessFlash;

  String _liveCue = 'Siap memindai ${BleDumbbellService.targetDeviceName} via Bluetooth LE...';
  String get liveCue => _liveCue;

  int _detectedLandmarksCount = 0;
  int get detectedLandmarksCount => _detectedLandmarksCount;

  // Arah sumbu X untuk sisi KIRI anatomis tubuh (+1.0 jika leftShoulder.x > rightShoulder.x saat menghadap kamera)
  double _leftDirectionSign = 1.0;

  // Hitung Mundur Aba-Aba (3, 2, 1, 0 = MULAI!)
  int _countdownValue = 3;
  int get countdownValue => _countdownValue;

  DateTime? _lastFrameTime;
  Timer? _transitionTimer;
  Timer? _countdownTimer;

  // Callback saat seluruh kalibrasi selesai dan sesi siap dimulai
  final VoidCallback onCalibrationComplete;

  CalibrationService({
    required this.bleService,
    required this.onCalibrationComplete,
  }) {
    bleService.addListener(_onBleStatusChanged);
    _syncCueFromBle();

    // Jika perangkat sudah terhubung sejak awal, otomatis lanjut ke tahap berikutnya
    if (bleService.isConnected) {
      _handleBleConnectedSuccess();
    }
  }

  void _onBleStatusChanged() {
    if (_step == CalibrationStep.connectEsp) {
      _syncCueFromBle();
      if (bleService.isConnected && !_stepSuccessFlash) {
        _handleBleConnectedSuccess();
        return;
      }
    }
    notifyListeners();
  }

  void _syncCueFromBle() {
    if (_step != CalibrationStep.connectEsp || _stepSuccessFlash) return;
    _liveCue = bleService.statusMessage;
  }

  void _handleBleConnectedSuccess() {
    _espSkippedCameraOnly = false;
    _stepSuccessFlash = true;
    _liveCue = '${BleDumbbellService.targetDeviceName} terhubung! Data Edge Impulse IMU siap.';
    HapticFeedback.mediumImpact();
    SystemSound.play(SystemSoundType.click);
    notifyListeners();

    _transitionTimer?.cancel();
    _transitionTimer = Timer(const Duration(milliseconds: 900), () {
      if (_step == CalibrationStep.connectEsp) {
        _advanceTo(CalibrationStep.spreadArms);
      }
    });
  }

  /// Indeks langkah saat ini untuk indikator stepper (0..3)
  int get currentStepIndex {
    switch (_step) {
      case CalibrationStep.connectEsp:
        return 0;
      case CalibrationStep.spreadArms:
        return 1;
      case CalibrationStep.turnRight:
        return 2;
      case CalibrationStep.turnLeft:
        return 3;
      case CalibrationStep.countdown:
      case CalibrationStep.ready:
        return 4;
    }
  }

  String get stepTitle {
    switch (_step) {
      case CalibrationStep.connectEsp:
        return 'Koneksi Smart Dumbbell';
      case CalibrationStep.spreadArms:
        return 'Rentangkan Kedua Tangan';
      case CalibrationStep.turnRight:
        return 'Hadap ke Kanan';
      case CalibrationStep.turnLeft:
        return 'Hadap ke Kiri';
      case CalibrationStep.countdown:
        return 'Bersiap Memulai Sesi';
      case CalibrationStep.ready:
        return 'Sesi Aktif';
    }
  }

  String get stepSubtitle {
    switch (_step) {
      case CalibrationStep.connectEsp:
        return 'Pastikan modul ESP32-S3 pada Smart Dumbbell menyala dan siap mengirim data sensor IMU.';
      case CalibrationStep.spreadArms:
        return 'Berdiri mundur 1.5 - 2.5 meter, lalu lebarkan kedua lengan sejajar bahu (T-Pose) untuk uji 33 titik MediaPipe.';
      case CalibrationStep.turnRight:
        return 'Putar tubuh Anda menghadap ke kanan untuk memastikan kamera membaca sudut siku dan punggung.';
      case CalibrationStep.turnLeft:
        return 'Sekarang putar tubuh Anda menghadap ke kiri untuk memastikan pelacakan seimbang dari kedua sisi.';
      case CalibrationStep.countdown:
        return 'Semua sensor & kamera MediaPipe terkalibrasi. Ambil posisi awal latihan Anda!';
      case CalibrationStep.ready:
        return 'Kalibrasi selesai.';
    }
  }

  // ==========================================
  // TAHAP 1: KONEKSI ESP32-S3 BLE ASLI
  // ==========================================
  Future<void> startEspScan() async {
    if (_step != CalibrationStep.connectEsp || _stepSuccessFlash) return;
    await bleService.scanAndConnect();
  }

  Future<void> connectEspDevice() async {
    if (_step != CalibrationStep.connectEsp || _stepSuccessFlash) return;
    await bleService.scanAndConnect();
  }

  void continueCameraOnlyWithoutEsp() {
    if (_step != CalibrationStep.connectEsp || _stepSuccessFlash) return;
    _espSkippedCameraOnly = true;
    _stepSuccessFlash = true;
    _liveCue = 'Melanjutkan dengan Mode Kamera MediaPipe (tanpa BLE).';
    HapticFeedback.lightImpact();
    notifyListeners();

    _transitionTimer?.cancel();
    _transitionTimer = Timer(const Duration(milliseconds: 650), () {
      _advanceTo(CalibrationStep.spreadArms);
    });
  }

  // ==========================================
  // TAHAP 2, 3, 4: EVALUASI POSE MEDIAPIPE REAL-TIME
  // ==========================================
  void evaluatePose(Pose? pose) {
    if (_step == CalibrationStep.connectEsp ||
        _step == CalibrationStep.countdown ||
        _step == CalibrationStep.ready ||
        _stepSuccessFlash) {
      return;
    }

    final now = DateTime.now();
    final dtMs = _lastFrameTime != null
        ? now.difference(_lastFrameTime!).inMilliseconds.clamp(16, 250)
        : 50;
    _lastFrameTime = now;

    if (pose == null) {
      _detectedLandmarksCount = 0;
      _isPoseMatched = false;
      _decayProgress(dtMs);
      _liveCue = 'Tubuh belum terlihat. Posisikan badan di depan kamera.';
      notifyListeners();
      return;
    }

    // Hitung berapa titik dari 33 landmark MediaPipe yang terlihat jelas
    _detectedLandmarksCount = pose.landmarks.values
        .where((lm) => lm.likelihood >= 0.45)
        .length;

    bool matched = false;
    String cue = _liveCue;
    int requiredHoldMs = 1400;

    switch (_step) {
      case CalibrationStep.spreadArms:
        requiredHoldMs = 1500;
        final eval = _checkSpreadArms(pose);
        matched = eval.matched;
        cue = eval.message;
        break;
      case CalibrationStep.turnRight:
        requiredHoldMs = 1200;
        final eval = _checkTurnDirection(pose, expectRight: true);
        matched = eval.matched;
        cue = eval.message;
        break;
      case CalibrationStep.turnLeft:
        requiredHoldMs = 1200;
        final eval = _checkTurnDirection(pose, expectRight: false);
        matched = eval.matched;
        cue = eval.message;
        break;
      default:
        break;
    }

    _isPoseMatched = matched;
    _liveCue = cue;

    if (matched) {
      _holdProgress = (_holdProgress + (dtMs / requiredHoldMs)).clamp(0.0, 1.0);
      if (_holdProgress >= 1.0) {
        _completeCurrentPoseStep();
        return;
      }
    } else {
      _decayProgress(dtMs);
    }

    notifyListeners();
  }

  void _decayProgress(int dtMs) {
    // Penurunan lembut agar tidak langsung 0 jika ada 1-2 frame goyang
    _holdProgress = (_holdProgress - (dtMs / 1800.0)).clamp(0.0, 1.0);
  }

  // Evaluasi T-Pose (Melebarkan Kedua Tangan)
  _StepEvalResult _checkSpreadArms(Pose pose) {
    final lShoulder = pose.landmarks[PoseLandmarkType.leftShoulder];
    final rShoulder = pose.landmarks[PoseLandmarkType.rightShoulder];
    final lElbow = pose.landmarks[PoseLandmarkType.leftElbow];
    final rElbow = pose.landmarks[PoseLandmarkType.rightElbow];
    final lWrist = pose.landmarks[PoseLandmarkType.leftWrist];
    final rWrist = pose.landmarks[PoseLandmarkType.rightWrist];

    final allVisible = [lShoulder, rShoulder, lElbow, rElbow, lWrist, rWrist]
        .every((lm) => lm != null && lm.likelihood >= 0.45);

    if (!allVisible) {
      return const _StepEvalResult(
        false,
        'Mundur sedikit agar kedua bahu, siku, dan tangan masuk ke bingkai kamera.',
      );
    }

    final shoulderWidth = (lShoulder!.x - rShoulder!.x).abs();
    if (shoulderWidth < 18.0) {
      return const _StepEvalResult(
        false,
        'Hadapkan badan lurus ke kamera terlebih dahulu.',
      );
    }

    // Kalibrasi otomatis orientasi sumbu X perangkat (depan/belakang) dari posisi bahu saat menghadap lurus
    _leftDirectionSign = (lShoulder.x >= rShoulder.x) ? 1.0 : -1.0;

    final wristSpan = (lWrist!.x - rWrist!.x).abs();
    final leftLevelDiff = (lWrist.y - lShoulder.y).abs();
    final rightLevelDiff = (rWrist.y - rShoulder.y).abs();

    final leftElbowAngle = _calculateAngle(lShoulder, lElbow!, lWrist);
    final rightElbowAngle = _calculateAngle(rShoulder, rElbow!, rWrist);

    // 1. Cek bentangan tangan melebar ke samping
    if (wristSpan < shoulderWidth * 1.95) {
      return const _StepEvalResult(
        false,
        'Rentangkan kedua lengan lebih lebar ke samping kiri dan kanan.',
      );
    }

    // 2. Cek ketinggian pergelangan tangan sejajar bahu
    final maxVerticalOffset = shoulderWidth * 1.1;
    if (leftLevelDiff > maxVerticalOffset || rightLevelDiff > maxVerticalOffset) {
      return const _StepEvalResult(
        false,
        'Luruskan kedua lengan sejajar dengan bahu (membentuk huruf T).',
      );
    }

    // 3. Cek lengan cukup lurus
    if (leftElbowAngle < 120.0 || rightElbowAngle < 120.0) {
      return const _StepEvalResult(
        false,
        'Luruskan kedua siku Anda saat merentangkan tangan.',
      );
    }

    return _StepEvalResult(
      true,
      'Sempurna! $_detectedLandmarksCount/33 titik terdeteksi. Tahan sebentar...',
    );
  }

  // Evaluasi Hadap Kanan / Hadap Kiri
  _StepEvalResult _checkTurnDirection(Pose pose, {required bool expectRight}) {
    final nose = pose.landmarks[PoseLandmarkType.nose];
    final lEar = pose.landmarks[PoseLandmarkType.leftEar];
    final rEar = pose.landmarks[PoseLandmarkType.rightEar];
    final lShoulder = pose.landmarks[PoseLandmarkType.leftShoulder];
    final rShoulder = pose.landmarks[PoseLandmarkType.rightShoulder];
    final lHip = pose.landmarks[PoseLandmarkType.leftHip];
    final rHip = pose.landmarks[PoseLandmarkType.rightHip];

    if (nose == null ||
        lShoulder == null ||
        rShoulder == null ||
        nose.likelihood < 0.4 ||
        (lShoulder.likelihood < 0.4 && rShoulder.likelihood < 0.4)) {
      return const _StepEvalResult(
        false,
        'Pastikan kepala dan bahu Anda terlihat jelas di kamera.',
      );
    }

    final midShoulderX = (lShoulder.x + rShoulder.x) / 2.0;
    final midShoulderY = (lShoulder.y + rShoulder.y) / 2.0;
    final shoulderWidth = (lShoulder.x - rShoulder.x).abs();

    // Gunakan tinggi torso sebagai skala normalisasi jika pinggul terdeteksi
    double bodyScale = max(shoulderWidth, 70.0);
    if (lHip != null && rHip != null && (lHip.likelihood > 0.4 || rHip.likelihood > 0.4)) {
      final midHipY = (lHip.y + rHip.y) / 2.0;
      final torsoH = (midHipY - midShoulderY).abs();
      if (torsoH > 40.0) {
        bodyScale = torsoH;
      }
    }

    // Normalisasi arah hidung dengan _leftDirectionSign hasil kalibrasi T-Pose:
    // signedNoseOffset < 0 -> Hadap KANAN anatomis user
    // signedNoseOffset > 0 -> Hadap KIRI anatomis user
    final signedNoseOffset = (nose.x - midShoulderX) * _leftDirectionSign;

    // Cek juga jarak relatif hidung terhadap telinga yang menghadap kamera
    final facingRightByEar = lEar != null &&
        lEar.likelihood > 0.4 &&
        ((lEar.x - nose.x) * _leftDirectionSign) > bodyScale * 0.08;
    final facingLeftByEar = rEar != null &&
        rEar.likelihood > 0.4 &&
        ((nose.x - rEar.x) * _leftDirectionSign) > bodyScale * 0.08;

    // Cek proyeksi lebar bahu menyempit + kedalaman Z (negatif = lebih dekat ke kamera)
    final isProfileNarrow = shoulderWidth < bodyScale * 0.72;
    final leftCloser = lShoulder.z < rShoulder.z;
    final rightCloser = rShoulder.z < lShoulder.z;

    final isTurningRight =
        (signedNoseOffset < -(bodyScale * 0.07)) ||
        (facingRightByEar && !facingLeftByEar) ||
        (isProfileNarrow && leftCloser && signedNoseOffset <= 0);

    final isTurningLeft =
        (signedNoseOffset > (bodyScale * 0.07)) ||
        (facingLeftByEar && !facingRightByEar) ||
        (isProfileNarrow && rightCloser && signedNoseOffset >= 0);

    if (expectRight) {
      if (isTurningRight && !isTurningLeft) {
        return const _StepEvalResult(
          true,
          'Bagus! Posisi hadap kanan terbaca. Tahan sebentar...',
        );
      }
      if (isTurningLeft && !isTurningRight) {
        return const _StepEvalResult(
          false,
          'Arah terbalik! Putar tubuh ke arah KANAN Anda.',
        );
      }
      return const _StepEvalResult(
        false,
        'Putar badan dan wajah Anda menghadap ke kanan (sekitar 60° - 90°).',
      );
    } else {
      if (isTurningLeft && !isTurningRight) {
        return const _StepEvalResult(
          true,
          'Bagus! Posisi hadap kiri terbaca. Tahan sebentar...',
        );
      }
      if (isTurningRight && !isTurningLeft) {
        return const _StepEvalResult(
          false,
          'Arah terbalik! Putar tubuh ke arah KIRI Anda.',
        );
      }
      return const _StepEvalResult(
        false,
        'Putar badan dan wajah Anda menghadap ke kiri (sekitar 60° - 90°).',
      );
    }
  }

  void _completeCurrentPoseStep() {
    _stepSuccessFlash = true;
    _holdProgress = 1.0;
    _isPoseMatched = true;
    HapticFeedback.mediumImpact();
    SystemSound.play(SystemSoundType.click);

    CalibrationStep nextStep;
    switch (_step) {
      case CalibrationStep.spreadArms:
        _liveCue = 'MediaPipe 33 titik aktif & terkalibrasi!';
        nextStep = CalibrationStep.turnRight;
        break;
      case CalibrationStep.turnRight:
        _liveCue = 'Profil sisi kanan terverifikasi!';
        nextStep = CalibrationStep.turnLeft;
        break;
      case CalibrationStep.turnLeft:
        _liveCue = 'Profil sisi kiri terverifikasi! Siap latihan.';
        nextStep = CalibrationStep.countdown;
        break;
      default:
        nextStep = CalibrationStep.countdown;
        break;
    }

    notifyListeners();

    _transitionTimer?.cancel();
    _transitionTimer = Timer(const Duration(milliseconds: 900), () {
      _advanceTo(nextStep);
    });
  }

  void _advanceTo(CalibrationStep next) {
    _step = next;
    _holdProgress = 0.0;
    _isPoseMatched = false;
    _stepSuccessFlash = false;
    _lastFrameTime = null;

    if (next == CalibrationStep.spreadArms) {
      _liveCue = 'Rentangkan kedua tangan sejajar bahu...';
    } else if (next == CalibrationStep.turnRight) {
      _liveCue = 'Putar tubuh Anda menghadap ke kanan...';
    } else if (next == CalibrationStep.turnLeft) {
      _liveCue = 'Putar tubuh Anda menghadap ke kiri...';
    } else if (next == CalibrationStep.countdown) {
      _startCountdown();
      return;
    }

    notifyListeners();
  }

  // ==========================================
  // TAHAP 5: ABA-ABA HITUNG MUNDUR (3 - 2 - 1 - MULAI!)
  // ==========================================
  void _startCountdown() {
    _countdownValue = 3;
    _liveCue = 'Ambil posisi siap! Latihan dimulai dalam...';
    HapticFeedback.lightImpact();
    SystemSound.play(SystemSoundType.click);
    notifyListeners();

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _countdownValue--;
      if (_countdownValue > 0) {
        HapticFeedback.lightImpact();
        SystemSound.play(SystemSoundType.click);
        notifyListeners();
      } else if (_countdownValue == 0) {
        _liveCue = 'MULAI LATIHAN SEKARANG!';
        HapticFeedback.heavyImpact();
        SystemSound.play(SystemSoundType.click);
        notifyListeners();
      } else {
        timer.cancel();
        _step = CalibrationStep.ready;
        notifyListeners();
        onCalibrationComplete();
      }
    });
  }

  /// Konfirmasi manual / simulasi langkah saat ini (berguna saat demo di meja atau mode simulator)
  void simulatePassCurrentStep() {
    if (_step == CalibrationStep.connectEsp) {
      connectEspDevice();
    } else if (_step == CalibrationStep.spreadArms ||
        _step == CalibrationStep.turnRight ||
        _step == CalibrationStep.turnLeft) {
      _completeCurrentPoseStep();
    }
  }

  /// Lewati seluruh persiapan dan langsung hitung mundur / mulai
  void skipAllCalibration() {
    _transitionTimer?.cancel();
    _countdownTimer?.cancel();
    _step = CalibrationStep.ready;
    notifyListeners();
    onCalibrationComplete();
  }

  double _calculateAngle(PoseLandmark a, PoseLandmark b, PoseLandmark c) {
    final radians = atan2(c.y - b.y, c.x - b.x) - atan2(a.y - b.y, a.x - b.x);
    var angle = (radians * 180.0 / pi).abs();
    if (angle > 180.0) {
      angle = 360.0 - angle;
    }
    return angle;
  }

  @override
  void dispose() {
    bleService.removeListener(_onBleStatusChanged);
    _transitionTimer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }
}

class _StepEvalResult {
  final bool matched;
  final String message;

  const _StepEvalResult(this.matched, this.message);
}
