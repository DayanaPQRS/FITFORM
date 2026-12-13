import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

enum RepStage { down, up }

class PoseEvaluationResult {
  final double elbowAngle;
  final double torsoSwayAngle;
  final bool isTrackingValid;
  final bool isPostureGood;
  final String feedback;
  final bool repCompleted;
  final bool isRepValid;
  final Pose? pose;

  const PoseEvaluationResult({
    required this.elbowAngle,
    required this.torsoSwayAngle,
    required this.isTrackingValid,
    required this.isPostureGood,
    required this.feedback,
    this.repCompleted = false,
    this.isRepValid = true,
    this.pose,
  });
}

class PoseDetectorService {
  late final PoseDetector _poseDetector;
  RepStage _stage = RepStage.down;
  double _maxSwayDuringRep = 0.0;
  bool _isProcessing = false;

  PoseDetectorService() {
    _poseDetector = PoseDetector(
      options: PoseDetectorOptions(
        mode: PoseDetectionMode.stream,
        model: PoseDetectionModel.base,
      ),
    );
  }

  void reset() {
    _stage = RepStage.down;
    _maxSwayDuringRep = 0.0;
    _isProcessing = false;
  }

  void close() {
    _poseDetector.close();
  }

  Future<PoseEvaluationResult?> processImage(
    InputImage inputImage, {
    double minElbowTarget = 55.0,
    double maxElbowTarget = 145.0,
    double maxTorsoSwayThreshold = 15.0,
  }) async {
    if (_isProcessing) return null;
    _isProcessing = true;

    try {
      final poses = await _poseDetector.processImage(inputImage);
      if (poses.isEmpty) {
        return const PoseEvaluationResult(
          elbowAngle: 150.0,
          torsoSwayAngle: 0.0,
          isTrackingValid: false,
          isPostureGood: false,
          feedback: 'Posisikan seluruh tubuh bagian atas di depan kamera',
        );
      }

      final pose = poses.first;
      return _evaluatePose(
        pose,
        minElbowTarget: minElbowTarget,
        maxElbowTarget: maxElbowTarget,
        maxTorsoSwayThreshold: maxTorsoSwayThreshold,
      );
    } catch (e) {
      debugPrint('Pose detection error: $e');
      return null;
    } finally {
      _isProcessing = false;
    }
  }

  PoseEvaluationResult _evaluatePose(
    Pose pose, {
    required double minElbowTarget,
    required double maxElbowTarget,
    required double maxTorsoSwayThreshold,
  }) {
    // 1. Dapatkan Landmark Sisi Kanan dan Kiri
    final leftShoulder = pose.landmarks[PoseLandmarkType.leftShoulder];
    final leftElbow = pose.landmarks[PoseLandmarkType.leftElbow];
    final leftWrist = pose.landmarks[PoseLandmarkType.leftWrist];
    final leftHip = pose.landmarks[PoseLandmarkType.leftHip];

    final rightShoulder = pose.landmarks[PoseLandmarkType.rightShoulder];
    final rightElbow = pose.landmarks[PoseLandmarkType.rightElbow];
    final rightWrist = pose.landmarks[PoseLandmarkType.rightWrist];
    final rightHip = pose.landmarks[PoseLandmarkType.rightHip];

    // Evaluasi kejelasan deteksi (Pilih sisi tangan dengan confidence/likelihood tertinggi)
    final leftConfidence = (leftShoulder?.likelihood ?? 0) +
        (leftElbow?.likelihood ?? 0) +
        (leftWrist?.likelihood ?? 0);
    final rightConfidence = (rightShoulder?.likelihood ?? 0) +
        (rightElbow?.likelihood ?? 0) +
        (rightWrist?.likelihood ?? 0);

    final useLeft = leftConfidence >= rightConfidence;

    final shoulder = useLeft ? leftShoulder : rightShoulder;
    final elbow = useLeft ? leftElbow : rightElbow;
    final wrist = useLeft ? leftWrist : rightWrist;
    final hip = useLeft ? leftHip : rightHip;

    if (shoulder == null || elbow == null || wrist == null) {
      return PoseEvaluationResult(
        elbowAngle: 150.0,
        torsoSwayAngle: 0.0,
        isTrackingValid: false,
        isPostureGood: false,
        feedback: 'Mencari sendi bahu, siku, dan pergelangan tangan...',
        pose: pose,
      );
    }

    // 2. Hitung Sudut Siku (Elbow ROM)
    final elbowAngle = _calculateAngle(shoulder, elbow, wrist);

    // 3. Hitung Sudut Ayunan Torso (Torso Sway)
    double torsoSway = 0.0;
    if (shoulder != null && hip != null) {
      torsoSway = _calculateTorsoSway(shoulder, hip);
    }

    // Catat ayunan maksimum selama fase repetisi aktif
    if (torsoSway > _maxSwayDuringRep) {
      _maxSwayDuringRep = torsoSway;
    }

    // 4. State Machine Repetisi
    bool repCompleted = false;
    bool isRepValid = true;
    String feedback = 'Gerakan stabil. Teruskan.';

    // Fase Naik (Fleksi / Angkat Beban)
    if (elbowAngle <= minElbowTarget) {
      if (_stage == RepStage.down) {
        _stage = RepStage.up;
      }
      feedback = 'Puncak kontraksi tercapai. Turunkan terkontrol.';
    }

    // Fase Turun (Ekstensi / Kembali ke Posisi Awal)
    if (elbowAngle >= maxElbowTarget && _stage == RepStage.up) {
      _stage = RepStage.down;
      repCompleted = true;

      // Evaluasi apakah repetisi sah atau curang (cheating rep)
      if (_maxSwayDuringRep > maxTorsoSwayThreshold) {
        isRepValid = false;
        feedback = 'Repetisi anomali! Badan berayun terlalu banyak (${_maxSwayDuringRep.toInt()}°).';
      } else {
        isRepValid = true;
        feedback = 'Repetisi sempurna! Rentang gerak penuh tercapai.';
      }

      // Reset sway counter untuk repetisi berikutnya
      _maxSwayDuringRep = 0.0;
    }

    final isPostureGood = torsoSway <= maxTorsoSwayThreshold;
    if (!isPostureGood && !repCompleted) {
      feedback = 'Peringatan: Kunci posisi tubuh! Jangan mengayun (${torsoSway.toInt()}°).';
    }

    return PoseEvaluationResult(
      elbowAngle: elbowAngle,
      torsoSwayAngle: torsoSway,
      isTrackingValid: true,
      isPostureGood: isPostureGood,
      feedback: feedback,
      repCompleted: repCompleted,
      isRepValid: isRepValid,
      pose: pose,
    );
  }

  // Trigonometri Sudut 3 Titik (A - B - C) dengan Titik Siku sebagai Vertex B
  double _calculateAngle(PoseLandmark a, PoseLandmark b, PoseLandmark c) {
    final radians = atan2(c.y - b.y, c.x - b.x) - atan2(a.y - b.y, a.x - b.x);
    var angle = (radians * 180.0 / pi).abs();
    if (angle > 180.0) {
      angle = 360.0 - angle;
    }
    return double.parse(angle.toStringAsFixed(1));
  }

  // Sudut Kemiringan Garis Bahu-Pinggul terhadap Sumbu Vertikal Gravitasi
  double _calculateTorsoSway(PoseLandmark shoulder, PoseLandmark hip) {
    final dx = (shoulder.x - hip.x).abs();
    final dy = (shoulder.y - hip.y).abs();
    if (dy == 0) return 0.0;
    final radians = atan2(dx, dy);
    final angle = (radians * 180.0 / pi).abs();
    return double.parse(angle.toStringAsFixed(1));
  }
}
