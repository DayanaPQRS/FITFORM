import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import '../services/pose_detector_service.dart';
import '../theme/app_theme.dart';

class CameraPoseView extends StatefulWidget {
  final double minElbowTarget;
  final double maxElbowTarget;
  final double maxTorsoSwayThreshold;
  final ValueChanged<PoseEvaluationResult> onPoseEvaluated;
  final bool isCalibrating;

  const CameraPoseView({
    super.key,
    required this.minElbowTarget,
    required this.maxElbowTarget,
    required this.maxTorsoSwayThreshold,
    required this.onPoseEvaluated,
    this.isCalibrating = false,
  });

  @override
  State<CameraPoseView> createState() => CameraPoseViewState();
}

class CameraPoseViewState extends State<CameraPoseView> with WidgetsBindingObserver {
  List<CameraDescription> _cameras = [];
  CameraController? _cameraController;
  int _cameraIndex = 0; // 0: biasanya belakang, 1: biasanya depan

  final PoseDetectorService _poseService = PoseDetectorService();
  bool _isDetecting = false;
  Pose? _latestPose;
  bool _isPostureGood = true;

  bool _isCameraReady = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopLiveStream();
    _cameraController?.dispose();
    _poseService.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final CameraController? controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;

    if (state == AppLifecycleState.inactive) {
      _stopLiveStream();
    } else if (state == AppLifecycleState.resumed) {
      _startLiveStream();
    }
  }

  Future<void> _initializeCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() {
          _errorMessage = 'Tidak ditemukan kamera pada perangkat ini.';
        });
        return;
      }

      // Cari kamera depan terlebih dahulu (agar pengguna bisa melihat postur sendiri)
      int frontIndex = _cameras.indexWhere(
        (cam) => cam.lensDirection == CameraLensDirection.front,
      );
      _cameraIndex = frontIndex != -1 ? frontIndex : 0;

      await _setupCameraController(_cameras[_cameraIndex]);
    } catch (e) {
      setState(() {
        _errorMessage = 'Gagal mengakses kamera: $e';
      });
    }
  }

  Future<void> _setupCameraController(CameraDescription camera) async {
    final controller = CameraController(
      camera,
      ResolutionPreset.medium, // 720p / 480p ideal untuk AI Pose tanpa lag/overheating
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid
          ? ImageFormatGroup.nv21 // Format standar tercepat untuk ML Kit di Android
          : ImageFormatGroup.bgra8888,
    );

    _cameraController = controller;

    try {
      await controller.initialize();
      if (!mounted) return;

      // Atur zoom kamera ke level minimum (bidang pandang selebar & sejauh mungkin)
      try {
        final minZoom = await controller.getMinZoomLevel();
        await controller.setZoomLevel(minZoom);
      } catch (e) {
        debugPrint('Set min zoom optional warning: $e');
      }

      setState(() {
        _isCameraReady = true;
        _errorMessage = null;
      });

      _startLiveStream();
    } catch (e) {
      setState(() {
        _errorMessage = 'Inisialisasi kamera gagal: $e';
      });
    }
  }

  void _startLiveStream() {
    if (_cameraController == null || !_cameraController!.value.isInitialized) return;

    _cameraController!.startImageStream((CameraImage image) {
      if (_isDetecting) return;
      _isDetecting = true;

      _processCameraImage(image).then((_) {
        _isDetecting = false;
      });
    });
  }

  Future<void> _stopLiveStream() async {
    if (_cameraController != null && _cameraController!.value.isStreamingImages) {
      await _cameraController!.stopImageStream();
    }
  }

  Future<void> switchCamera() => _switchCamera();

  void resetPoseState() {
    _poseService.reset();
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2) return;
    await _stopLiveStream();
    await _cameraController?.dispose();

    setState(() {
      _isCameraReady = false;
      _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    });

    await _setupCameraController(_cameras[_cameraIndex]);
  }

  Future<void> _processCameraImage(CameraImage image) async {
    final camera = _cameras[_cameraIndex];
    final sensorOrientation = camera.sensorOrientation;

    InputImageRotation? rotation;
    if (Platform.isAndroid) {
      var rotationCompensation = 0;
      if (camera.lensDirection == CameraLensDirection.front) {
        rotationCompensation = (sensorOrientation + 0) % 360;
      } else {
        rotationCompensation = (sensorOrientation - 0 + 360) % 360;
      }
      rotation = InputImageRotationValue.fromRawValue(rotationCompensation);
    }
    rotation ??= InputImageRotation.rotation0deg;

    // Format NV21 untuk Android
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return;

    // Gabungkan plane data gambar
    final allBytes = WriteBuffer();
    for (final Plane plane in image.planes) {
      allBytes.putUint8List(plane.bytes);
    }
    final bytes = allBytes.done().buffer.asUint8List();

    final inputImage = InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );

    final result = await _poseService.processImage(
      inputImage,
      minElbowTarget: widget.minElbowTarget,
      maxElbowTarget: widget.maxElbowTarget,
      maxTorsoSwayThreshold: widget.maxTorsoSwayThreshold,
    );

    if (result != null && mounted) {
      setState(() {
        _latestPose = result.pose;
        _isPostureGood = result.isPostureGood;
      });
      widget.onPoseEvaluated(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_errorMessage != null) {
      return Container(
        color: AppColors.charcoalSurface,
        padding: const EdgeInsets.all(20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.camera_alt_outlined, color: AppColors.warningRedLight, size: 40),
              const SizedBox(height: 12),
              Text(
                'Kamera Tidak Tersedia',
                style: AppTypography.heading(fontSize: 16),
              ),
              const SizedBox(height: 6),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: AppTypography.roboto(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      );
    }

    if (!_isCameraReady || _cameraController == null) {
      return Container(
        color: AppColors.charcoalSurface,
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.spinachGreenLight),
              SizedBox(height: 14),
              Text(
                'Menginisialisasi Kamera MediaPipe...',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }

    final isFrontCamera = _cameras[_cameraIndex].lensDirection == CameraLensDirection.front;
    final previewSize = _cameraController!.value.previewSize;
    // Di Android portrait, previewSize berorientasi landscape (width > height),
    // sehingga rasio alami tampilan portrait adalah height / width (tanpa gepeng & tanpa crop).
    final double portraitAspectRatio = (previewSize != null && previewSize.width > 0 && previewSize.height > 0)
        ? (previewSize.height / previewSize.width)
        : (3.0 / 4.0);

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1 & 2. Live Camera Preview + Skeleton Overlay dengan rasio aspek natural (tidak gepeng & FoV penuh)
            Center(
              child: AspectRatio(
                aspectRatio: portraitAspectRatio,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CameraPreview(_cameraController!),
                    if (_latestPose != null && previewSize != null)
                      CustomPaint(
                        painter: _PoseSkeletonPainter(
                          pose: _latestPose!,
                          imageSize: previewSize,
                          isFrontCamera: isFrontCamera,
                          isPostureGood: _isPostureGood,
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // 3. Tombol Flip Kamera (Depan / Belakang) - saat kalibrasi ditangani di atas overlay
            if (!widget.isCalibrating)
              Positioned(
                top: 12,
                right: 12,
                child: InkWell(
                  onTap: _switchCamera,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.55),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withOpacity(0.3)),
                    ),
                    child: const Icon(
                      Icons.flip_camera_ios_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),

            // 4. Badge Kamera Aktif (disembunyikan saat kalibrasi agar tidak bertumpuk dengan stepper)
            if (!widget.isCalibrating)
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.6),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _isPostureGood ? AppColors.spinachGreen : AppColors.warningRed,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: _isPostureGood ? AppColors.spinachGreenLight : AppColors.warningRedLight,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isFrontCamera ? 'KAMERA DEPAN' : 'KAMERA BELAKANG',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// PAINTER OVERLAY KERANGKA MEDIAPIPE (33 LANDMARKS)
// ==========================================
class _PoseSkeletonPainter extends CustomPainter {
  final Pose pose;
  final Size imageSize;
  final bool isFrontCamera;
  final bool isPostureGood;

  _PoseSkeletonPainter({
    required this.pose,
    required this.imageSize,
    required this.isFrontCamera,
    required this.isPostureGood,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paintJoint = Paint()
      ..color = isPostureGood ? const Color(0xFF66BB6A) : const Color(0xFFEF5350)
      ..style = PaintingStyle.fill;

    final paintBone = Paint()
      ..color = isPostureGood
          ? const Color(0xFF43A047).withOpacity(0.85)
          : const Color(0xFFE53935).withOpacity(0.85)
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    final paintGlow = Paint()
      ..color = isPostureGood
          ? const Color(0xFF43A047).withOpacity(0.25)
          : const Color(0xFFE53935).withOpacity(0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.0;

    // Faktor Skala Koordinat Kamera ke Ukuran Layar Widget
    final double scaleX = size.width / imageSize.height; // Rotated 90 deg di Android
    final double scaleY = size.height / imageSize.width;

    Offset transform(PoseLandmark landmark) {
      double x = landmark.x * scaleX;
      double y = landmark.y * scaleY;

      // Mirroring horizontal jika menggunakan kamera depan
      if (isFrontCamera) {
        x = size.width - x;
      }
      return Offset(x, y);
    }

    void drawBone(PoseLandmarkType from, PoseLandmarkType to) {
      final p1 = pose.landmarks[from];
      final p2 = pose.landmarks[to];
      if (p1 != null && p2 != null && p1.likelihood > 0.4 && p2.likelihood > 0.4) {
        final off1 = transform(p1);
        final off2 = transform(p2);
        canvas.drawLine(off1, off2, paintGlow);
        canvas.drawLine(off1, off2, paintBone);
      }
    }

    // 1. Gambar Garis Kerangka (Bones)
    // Bahu ke Bahu
    drawBone(PoseLandmarkType.leftShoulder, PoseLandmarkType.rightShoulder);

    // Lengan Kiri
    drawBone(PoseLandmarkType.leftShoulder, PoseLandmarkType.leftElbow);
    drawBone(PoseLandmarkType.leftElbow, PoseLandmarkType.leftWrist);

    // Lengan Kanan
    drawBone(PoseLandmarkType.rightShoulder, PoseLandmarkType.rightElbow);
    drawBone(PoseLandmarkType.rightElbow, PoseLandmarkType.rightWrist);

    // Batang Tubuh (Torso)
    drawBone(PoseLandmarkType.leftShoulder, PoseLandmarkType.leftHip);
    drawBone(PoseLandmarkType.rightShoulder, PoseLandmarkType.rightHip);
    drawBone(PoseLandmarkType.leftHip, PoseLandmarkType.rightHip);

    // Kaki Bagian Atas
    drawBone(PoseLandmarkType.leftHip, PoseLandmarkType.leftKnee);
    drawBone(PoseLandmarkType.rightHip, PoseLandmarkType.rightKnee);

    // 2. Gambar Titik Sendi (Joint Dots)
    for (final landmark in pose.landmarks.values) {
      if (landmark.likelihood > 0.45) {
        final offset = transform(landmark);
        canvas.drawCircle(offset, 4.5, paintJoint);
        canvas.drawCircle(
          offset,
          2.0,
          Paint()..color = Colors.white,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PoseSkeletonPainter oldDelegate) {
    return oldDelegate.pose != pose ||
        oldDelegate.isPostureGood != isPostureGood ||
        oldDelegate.isFrontCamera != isFrontCamera;
  }
}
