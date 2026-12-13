import 'dart:async';
import 'package:flutter/services.dart';
import 'ble_dumbbell_service.dart';
import 'pose_detector_service.dart';
import 'workout_engine.dart';

/// Controller utama sesi latihan FITFORM yang mengintegrasikan:
/// 1. `BleDumbbellService` (XIAO ESP32-S3 + GY-BMI160 + Edge Impulse TinyML)
/// 2. Kamera `google_mlkit_pose_detection` (MediaPipe Pose 33 titik)
/// 3. Dua mode pemrosesan otomatis:
///    - Mode Uji Alat Mandiri (kamera dimatikan): langsung memakai payload BLE
///    - Mode Fusi Ganda (kamera + BLE aktif bersamaan): `isFinalValid = isBleValid && isCameraValid`
class WorkoutController extends WorkoutEngine {
  final BleDumbbellService bleService;

  StreamSubscription<BleTelemetryPayload>? _bleTelemetrySub;

  // ==========================================
  // STATE BLE REAL-TIME (EDGE IMPULSE TINYML)
  // ==========================================
  String _bleLabel = 'bicep_curl_diam';
  String get bleLabel => _bleLabel;

  double _bleConfidence = 0.0;
  double get bleConfidence => _bleConfidence;

  double _bleAnomaly = 0.0;
  double get bleAnomaly => _bleAnomaly;

  bool _isBleValid = true;
  bool get isBleValid => _isBleValid;

  int _bleValidReps = 0;
  int get bleValidReps => _bleValidReps;

  int _bleInvalidReps = 0;
  int get bleInvalidReps => _bleInvalidReps;

  bool _hasReceivedBlePayload = false;
  bool get hasReceivedBlePayload => _hasReceivedBlePayload;

  // Status kamera pose aktif (menentukan Mode Uji Alat Mandiri vs Mode Fusi Ganda)
  bool _isCameraPoseActive = true;
  bool get isCameraPoseActive => _isCameraPoseActive;

  // State validasi kamera pada jendela repetisi berjalan (untuk Mode Fusi Ganda)
  bool _isCameraTrackingValid = false;
  bool _isCameraPostureValid = true;
  double _maxCameraSwayInWindow = 0.0;
  double _minCameraElbowInWindow = 180.0;
  String? _cameraPostureWarning;

  // Debounce rep_event agar paket berulang dalam 500 ms tidak tercatat ganda
  DateTime? _lastRepEventTime;
  int _lastBleEventTotalCount = -1;

  // Baseline offset BLE per sesi agar sesi baru SELALU dimulai dari 0
  // meskipun XIAO ESP32-S3 belum di-reset secara fisik.
  bool _hasBleSessionBaseline = false;
  int _bleSessionBaseValidReps = 0;
  int _bleSessionBaseInvalidReps = 0;
  int _blePriorAccumulatedValid = 0;
  int _blePriorAccumulatedInvalid = 0;

  WorkoutController({
    required super.exercise,
    super.user,
    super.targetReps,
    super.onTargetRepsReached,
    required this.bleService,
    bool initialCameraActive = true,
  }) : _isCameraPoseActive = initialCameraActive {
    bleService.addListener(_onBleServiceChanged);
    _bleTelemetrySub = bleService.telemetryStream.listen(_handleBlePayload);
  }

  @override
  void start() {
    // Kunci baseline dari counter BLE terakhir sebelum sesi aktif,
    // sehingga sesi baru selalu dimulai tepat dari 0 tanpa harus reset fisik XIAO.
    final latest = bleService.latestPayload;
    if (latest != null) {
      _hasBleSessionBaseline = true;
      _bleSessionBaseValidReps = latest.reps;
      _bleSessionBaseInvalidReps = latest.invalid;
      _lastBleEventTotalCount = latest.reps + latest.invalid;
    } else {
      _hasBleSessionBaseline = false;
      _bleSessionBaseValidReps = 0;
      _bleSessionBaseInvalidReps = 0;
      _lastBleEventTotalCount = -1;
    }
    _blePriorAccumulatedValid = 0;
    _blePriorAccumulatedInvalid = 0;
    _lastRepEventTime = null;
    _resetCameraWindow();

    syncStandaloneBleCounters(validCount: 0, invalidCount: 0, notify: false);
    super.start();
  }

  BleConnectionStatus get bleConnectionStatus => bleService.status;
  bool get isBleConnected => bleService.isConnected;
  String get bleStatusMessage => bleService.statusMessage;
  String? get bleLastError => bleService.lastError;

  /// Mode pemrosesan aktif saat ini untuk informasi UI
  String get activeProcessingModeLabel {
    if (isBleConnected && _isCameraPoseActive) {
      return 'FUSI GANDA (BLE + MEDIAPIPE)';
    }
    if (isBleConnected && !_isCameraPoseActive) {
      return 'UJI ALAT MANDIRI (ESP32 BLE)';
    }
    if (!isBleConnected && _isCameraPoseActive) {
      return 'KAMERA AI (MEDIAPIPE SAJA)';
    }
    return 'MODE SIMULATOR';
  }

  /// Format ringkas badge Edge Impulse: mis. `IMU: bicep_curl_benar (94%)`
  String get edgeImpulseBadgeText {
    if (!isBleConnected) {
      return 'IMU: Belum Terhubung';
    }
    if (!_hasReceivedBlePayload) {
      return 'IMU: Menunggu data BLE...';
    }
    final pct = (_bleConfidence * 100).clamp(0, 100).toStringAsFixed(0);
    return 'IMU: $_bleLabel ($pct%)';
  }

  /// Ubah status aktif/nonaktif kamera pose secara dinamis
  void setCameraPoseActive(bool active) {
    if (_isCameraPoseActive == active) return;
    _isCameraPoseActive = active;
    _resetCameraWindow();
    notifyListeners();
  }

  Future<void> scanAndConnectBle() => bleService.scanAndConnect();
  Future<void> disconnectBle() => bleService.disconnect();

  void _onBleServiceChanged() {
    notifyListeners();
  }

  void _resetCameraWindow() {
    _maxCameraSwayInWindow = 0.0;
    _minCameraElbowInWindow = 180.0;
    _cameraPostureWarning = null;
  }

  // ==========================================
  // 1. PEMROSESAN FRAME KAMERA MEDIAPIPE POSE
  // ==========================================
  void processCameraPose(PoseEvaluationResult result) {
    if (state != WorkoutState.active || !_isCameraPoseActive) return;

    _isCameraTrackingValid = result.isTrackingValid;
    _isCameraPostureValid = result.isPostureGood;

    if (result.isTrackingValid) {
      if (result.torsoSwayAngle > _maxCameraSwayInWindow) {
        _maxCameraSwayInWindow = result.torsoSwayAngle;
      }
      if (result.elbowAngle < _minCameraElbowInWindow) {
        _minCameraElbowInWindow = result.elbowAngle;
      }

      if (!result.isPostureGood) {
        _cameraPostureWarning =
            'Koreksi Postur: Punggung terlalu mengayun (${result.torsoSwayAngle.toStringAsFixed(1)}°)! Kunci torso Anda.';
      }
    }

    // Jika BLE TERHUBUNG -> Mode Fusi Ganda:
    // Kamera hanya memperbarui sudut & peringatan postur secara live,
    // sementara pencatatan repetisi dipicu oleh `rep_event == true` dari BLE.
    if (isBleConnected) {
      if (result.isTrackingValid && !result.isPostureGood) {
        // Prioritas 1: Kesalahan postur kamera langsung ditampilkan
        updateLiveAngles(
          elbowAngle: result.elbowAngle,
          swayAngle: result.torsoSwayAngle,
        );
      } else {
        // Perbarui sudut tanpa menimpa pesan feedback BLE apabila postur aman
        _updateAnglesSilently(
          elbowAngle: result.elbowAngle,
          swayAngle: result.torsoSwayAngle,
        );
      }
      return;
    }

    // Jika BLE BELUM TERHUBUNG -> Kamera MediaPipe berjalan mandiri
    updateLiveAngles(
      elbowAngle: result.elbowAngle,
      swayAngle: result.torsoSwayAngle,
    );

    if (result.repCompleted) {
      _triggerCue(isValid: result.isRepValid);
      recordRepetition(
        isValid: result.isRepValid,
        anomalyReason: result.isRepValid ? null : result.feedback,
        peakJointAngle: result.elbowAngle,
        bodySwayAngle: result.torsoSwayAngle,
        imuConfidence: 0.0,
        poseConfidence: 0.95,
      );
      _resetCameraWindow();
    }
  }

  void _updateAnglesSilently({required double elbowAngle, required double swayAngle}) {
    final prevStatus = formStatus;
    final prevMsg = feedbackMessage;
    updateLiveAngles(elbowAngle: elbowAngle, swayAngle: swayAngle);
    setFeedbackStatus(status: prevStatus, message: prevMsg, notify: true);
  }

  // ==========================================
  // 2. PEMROSESAN PAYLOAD BLE (SETIAP 500 MS)
  // ==========================================
  void _handleBlePayload(BleTelemetryPayload payload) {
    _hasReceivedBlePayload = true;
    _bleLabel = payload.label;
    _bleConfidence = payload.conf;
    _bleAnomaly = payload.anom;
    _isBleValid = payload.valid;
    _bleValidReps = payload.reps;
    _bleInvalidReps = payload.invalid;

    // Jika sesi latihan belum aktif (masih persiapan atau sudah selesai), cukup simpan state BLE
    if (state != WorkoutState.active) {
      notifyListeners();
      return;
    }

    final bleFeedbackText = BleTelemetryPayload.feedbackForLabel(payload.label);

    // ------------------------------------------
    // MODE A: UJI ALAT MANDIRI (Kamera Nonaktif)
    // ------------------------------------------
    if (!_isCameraPoseActive) {
      // Kunci baseline pada paket BLE pertama setelah sesi dimulai (bila belum terkunci di start())
      if (!_hasBleSessionBaseline) {
        _hasBleSessionBaseline = true;
        _bleSessionBaseValidReps =
            (payload.repEvent && payload.valid && payload.reps > 0) ? payload.reps - 1 : payload.reps;
        _bleSessionBaseInvalidReps =
            (payload.repEvent && !payload.valid && payload.invalid > 0) ? payload.invalid - 1 : payload.invalid;
      }

      // Deteksi bila XIAO ESP32-S3 di-reset fisik di tengah sesi (counter alat turun di bawah baseline)
      if (payload.reps < _bleSessionBaseValidReps || payload.invalid < _bleSessionBaseInvalidReps) {
        _blePriorAccumulatedValid = validReps;
        _blePriorAccumulatedInvalid = anomalyReps;
        _bleSessionBaseValidReps = 0;
        _bleSessionBaseInvalidReps = 0;
      }

      final int sessionValidReps =
          _blePriorAccumulatedValid + (payload.reps - _bleSessionBaseValidReps).clamp(0, 999999);
      final int sessionInvalidReps =
          _blePriorAccumulatedInvalid + (payload.invalid - _bleSessionBaseInvalidReps).clamp(0, 999999);

      // Sinkronkan counter repetisi sah & anomali sesi ini (selalu mulai dari 0)
      syncStandaloneBleCounters(
        validCount: sessionValidReps,
        invalidCount: sessionInvalidReps,
        notify: false,
      );

      // Ubah warna indikator: Hijau (#4CAF50) jika valid == true, Merah menyala jika salah
      final FormStatus liveStatus = payload.isIdle
          ? FormStatus.neutral
          : (payload.valid ? FormStatus.good : FormStatus.anomaly);

      setFeedbackStatus(
        status: liveStatus,
        message: bleFeedbackText,
        notify: false,
      );

      // Saat rep_event == true: picu haptic/audio & catat ke daftar riwayat sesi
      if (payload.repEvent && _shouldAcceptRepEvent(payload)) {
        _triggerCue(isValid: payload.valid);
        appendRepetitionLog(
          isValid: payload.valid,
          anomalyReason: payload.valid ? null : bleFeedbackText,
          peakAcceleration: payload.anom,
          imuConfidence: payload.conf,
          poseConfidence: null,
          incrementCounters: false, // Counter sudah disinkronkan via baseline offset BLE
          customFeedback: bleFeedbackText,
        );
        return;
      }

      notifyListeners();
      return;
    }

    // ------------------------------------------
    // MODE B: FUSI GANDA (Kamera MediaPipe + BLE)
    // ------------------------------------------
    final bool cameraPostureCurrentlyGood =
        !_isCameraTrackingValid || (_isCameraPostureValid && _maxCameraSwayInWindow <= effectiveMaxTorsoSway);

    if (payload.repEvent && _shouldAcceptRepEvent(payload)) {
      // Gabungkan validasi alat (BLE) dan validasi sudut postur kamera
      final bool isCameraValid = cameraPostureCurrentlyGood;
      final bool isFinalValid = payload.valid && isCameraValid;

      _triggerCue(isValid: isFinalValid);

      if (isFinalValid) {
        appendRepetitionLog(
          isValid: true,
          anomalyReason: null,
          peakJointAngle: _minCameraElbowInWindow < 180.0 ? _minCameraElbowInWindow : currentElbowAngle,
          bodySwayAngle: _maxCameraSwayInWindow > 0 ? _maxCameraSwayInWindow : currentTorsoSwayAngle,
          peakAcceleration: payload.anom,
          imuConfidence: payload.conf,
          poseConfidence: _isCameraTrackingValid ? 0.95 : null,
          incrementCounters: true,
          customFeedback: bleFeedbackText,
        );
      } else {
        // Umpan Balik Prioritas:
        // Prioritas 1: Kesalahan postur punggung/siku dari kamera
        // Prioritas 2: Kesalahan ayunan dumbbell dari bleLabel
        final String priorityReason = !isCameraValid
            ? (_cameraPostureWarning ??
                'Koreksi Postur: Punggung terlalu mengayun (${_maxCameraSwayInWindow.toStringAsFixed(1)}°)! Kunci posisi torso.')
            : bleFeedbackText;

        appendRepetitionLog(
          isValid: false,
          anomalyReason: priorityReason,
          peakJointAngle: _minCameraElbowInWindow < 180.0 ? _minCameraElbowInWindow : currentElbowAngle,
          bodySwayAngle: _maxCameraSwayInWindow > 0 ? _maxCameraSwayInWindow : currentTorsoSwayAngle,
          peakAcceleration: payload.anom,
          imuConfidence: payload.conf,
          poseConfidence: _isCameraTrackingValid ? 0.95 : null,
          incrementCounters: true,
          customFeedback: priorityReason,
        );
      }

      _resetCameraWindow();
      return;
    }

    // Pembaruan status visual live di antara rep_event pada Mode Fusi Ganda
    if (!cameraPostureCurrentlyGood) {
      // Prioritas 1: Peringatan postur kamera
      setFeedbackStatus(
        status: FormStatus.anomaly,
        message: _cameraPostureWarning ??
            'Koreksi Postur: Punggung mulai mengayun (${currentTorsoSwayAngle.toStringAsFixed(1)}°)!',
      );
    } else if (!payload.isIdle && !payload.valid) {
      // Prioritas 2: Peringatan ayunan dumbbell dari Edge Impulse
      setFeedbackStatus(
        status: FormStatus.anomaly,
        message: bleFeedbackText,
      );
    } else if (!payload.isIdle && payload.valid) {
      setFeedbackStatus(
        status: FormStatus.good,
        message: bleFeedbackText,
      );
    } else {
      setFeedbackStatus(
        status: FormStatus.neutral,
        message: bleFeedbackText,
      );
    }
  }

  /// Mencegah double-trigger jika paket `rep_event: true` yang sama diterima berulang < 650 ms
  bool _shouldAcceptRepEvent(BleTelemetryPayload payload) {
    final now = DateTime.now();
    final totalFromBle = payload.reps + payload.invalid;

    if (_lastRepEventTime != null) {
      final elapsedMs = now.difference(_lastRepEventTime!).inMilliseconds;
      if (elapsedMs < 650 && totalFromBle == _lastBleEventTotalCount) {
        return false;
      }
    }

    _lastRepEventTime = now;
    _lastBleEventTotalCount = totalFromBle;
    return true;
  }

  /// Memicu haptic feedback & bunyi klik sistem setiap kali `rep_event == true`
  void _triggerCue({required bool isValid}) {
    try {
      if (isValid) {
        HapticFeedback.mediumImpact();
      } else {
        HapticFeedback.heavyImpact();
      }
      SystemSound.play(SystemSoundType.click);
    } catch (_) {}
  }

  @override
  Map<String, dynamic> toApiPayload({int? deviceId, String? notes}) {
    final targetInfo = hasTargetReps ? 'Target $targetReps reps' : 'Mode Bebas';
    final modeNote = notes ??
        'Sesi FITFORM ($activeProcessingModeLabel • $targetInfo • ${ageProfile.ageGroupLabel})';
    return super.toApiPayload(deviceId: deviceId, notes: modeNote);
  }

  @override
  void dispose() {
    bleService.removeListener(_onBleServiceChanged);
    _bleTelemetrySub?.cancel();
    super.dispose();
  }
}
