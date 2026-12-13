import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Status koneksi Bluetooth Low Energy ke Smart Dumbbell ESP32-S3
enum BleConnectionStatus {
  disconnected,
  scanning,
  connecting,
  connected,
}

/// Model payload JSON UTF-8 yang dikirim firmware ESP32-S3 + Edge Impulse setiap 500 ms
/// Format: {"label":"bicep_curl_benar","conf":0.94,"anom":0.32,"valid":true,"rep_event":true,"reps":1,"invalid":0}
class BleTelemetryPayload {
  final String label;
  final double conf;
  final double anom;
  final bool valid;
  final bool repEvent;
  final int reps;
  final int invalid;
  final DateTime receivedAt;

  const BleTelemetryPayload({
    required this.label,
    required this.conf,
    required this.anom,
    required this.valid,
    required this.repEvent,
    required this.reps,
    required this.invalid,
    required this.receivedAt,
  });

  factory BleTelemetryPayload.fromJson(Map<String, dynamic> json) {
    bool parseBool(dynamic val, {bool fallback = false}) {
      if (val is bool) return val;
      if (val is num) return val != 0;
      if (val is String) return val.toLowerCase() == 'true' || val == '1';
      return fallback;
    }

    double parseDouble(dynamic val, {double fallback = 0.0}) {
      if (val is num) return val.toDouble();
      if (val is String) return double.tryParse(val) ?? fallback;
      return fallback;
    }

    int parseInt(dynamic val, {int fallback = 0}) {
      if (val is int) return val;
      if (val is num) return val.toInt();
      if (val is String) return int.tryParse(val) ?? fallback;
      return fallback;
    }

    return BleTelemetryPayload(
      label: (json['label'] ?? 'bicep_curl_diam').toString().trim(),
      conf: parseDouble(json['conf']),
      anom: parseDouble(json['anom']),
      valid: parseBool(json['valid'], fallback: true),
      repEvent: parseBool(json['rep_event'], fallback: false),
      reps: parseInt(json['reps']),
      invalid: parseInt(json['invalid']),
      receivedAt: DateTime.now(),
    );
  }

  /// Mapping pesan umpan balik ramah pengguna dalam Bahasa Indonesia (Font Roboto)
  static String feedbackForLabel(String label) {
    switch (label.trim().toLowerCase()) {
      case 'bicep_curl_benar':
        return 'Gerakan stabil & rentang penuh. Pertahankan!';
      case 'bicep_curl_cepat':
        return 'Ayunan terlalu cepat! Kontrol tempo gerakan.';
      case 'bicep_curl_setengah':
        return 'Rentang gerak setengah! Ayunkan penuh.';
      case 'bicep_curl_acak':
        return 'Gerakan tidak beraturan terdeteksi.';
      case 'bicep_curl_diam':
        return 'Alat diam — siap memulai repetisi.';
      default:
        return 'Memantau pola gerakan sensor IMU ($label)...';
    }
  }

  String get indonesianFeedback => feedbackForLabel(label);

  bool get isIdle => label.trim().toLowerCase() == 'bicep_curl_diam';
}

/// Service mandiri untuk manajemen koneksi BLE ke perangkat keras Smart Dumbbell
/// (XIAO ESP32-S3 + GY-BMI160 + Edge Impulse TinyML)
class BleDumbbellService extends ChangeNotifier {
  // Spesifikasi perangkat BLE (HARUS SAMA PERSIS dengan firmware ESP32-S3)
  static const String targetDeviceName = 'FITFORM-Dumbbell';
  static const String serviceUuid = '4fafc201-1fb5-459e-8fcc-c5c9c331914b';
  static const String notifyCharacteristicUuid = 'beb5483e-36e1-4688-b7f5-ea07361b26a8';

  BleConnectionStatus _status = BleConnectionStatus.disconnected;
  BleConnectionStatus get status => _status;

  bool get isConnected => _status == BleConnectionStatus.connected;
  bool get isScanning => _status == BleConnectionStatus.scanning;
  bool get isConnecting => _status == BleConnectionStatus.connecting;

  String _statusMessage = 'Belum terhubung ke $targetDeviceName';
  String get statusMessage => _statusMessage;

  String? _lastError;
  String? get lastError => _lastError;

  BluetoothDevice? _connectedDevice;
  BluetoothDevice? get connectedDevice => _connectedDevice;

  BluetoothCharacteristic? _notifyCharacteristic;

  BleTelemetryPayload? _latestPayload;
  BleTelemetryPayload? get latestPayload => _latestPayload;

  final StreamController<BleTelemetryPayload> _telemetryController =
      StreamController<BleTelemetryPayload>.broadcast();
  Stream<BleTelemetryPayload> get telemetryStream => _telemetryController.stream;

  StreamSubscription<List<ScanResult>>? _scanResultsSub;
  StreamSubscription<bool>? _isScanningSub;
  StreamSubscription<BluetoothConnectionState>? _connectionStateSub;
  StreamSubscription<List<int>>? _notifySub;

  String _rxBuffer = '';
  bool _isDisposed = false;
  bool _connectInProgress = false;

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  void _setStatus(BleConnectionStatus newStatus, String message, {String? error}) {
    _status = newStatus;
    _statusMessage = message;
    _lastError = error;
    _safeNotify();
  }

  /// Meminta izin runtime BLE (Android 12+ dan Android <= 11)
  Future<bool> requestBlePermissions() async {
    if (!Platform.isAndroid) return true;

    try {
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();

      final scanOk = statuses[Permission.bluetoothScan]?.isGranted ?? false;
      final connectOk = statuses[Permission.bluetoothConnect]?.isGranted ?? false;
      final locationOk = statuses[Permission.locationWhenInUse]?.isGranted ?? false;

      // Di Android 12+, scan & connect wajib granted; di Android <= 11, location wajib granted
      if ((scanOk && connectOk) || locationOk) {
        return true;
      }

      _setStatus(
        BleConnectionStatus.disconnected,
        'Izin Bluetooth / Lokasi diperlukan untuk memindai $targetDeviceName.',
        error: 'Izin Bluetooth ditolak. Aktifkan izin Perangkat Sekitar & Lokasi di Pengaturan.',
      );
      return false;
    } catch (e) {
      debugPrint('[BLE] Permission request error: $e');
      return true; // Lanjutkan mencoba agar OS memunculkan dialog bila didukung
    }
  }

  /// Pindai perangkat BLE di sekitar dan otomatis sambungkan ke "FITFORM-Dumbbell"
  Future<void> scanAndConnect({Duration timeout = const Duration(seconds: 12)}) async {
    if (_status == BleConnectionStatus.scanning || _status == BleConnectionStatus.connecting) {
      return;
    }

    _lastError = null;
    _connectInProgress = false;

    // 1. Pastikan perangkat mendukung BLE
    try {
      final supported = await FlutterBluePlus.isSupported;
      if (!supported) {
        _setStatus(
          BleConnectionStatus.disconnected,
          'Perangkat ini tidak mendukung Bluetooth Low Energy (BLE).',
          error: 'Bluetooth LE tidak didukung.',
        );
        return;
      }
    } catch (e) {
      _setStatus(
        BleConnectionStatus.disconnected,
        'Gagal memeriksa dukungan BLE: $e',
        error: '$e',
      );
      return;
    }

    // 2. Minta izin runtime Android
    final hasPermissions = await requestBlePermissions();
    if (!hasPermissions) return;

    // 3. Pastikan adapter Bluetooth aktif
    try {
      final adapterState = await FlutterBluePlus.adapterState.first;
      if (adapterState != BluetoothAdapterState.on) {
        if (Platform.isAndroid) {
          try {
            await FlutterBluePlus.turnOn();
          } catch (_) {
            _setStatus(
              BleConnectionStatus.disconnected,
              'Bluetooth mati. Nyalakan Bluetooth untuk menghubungkan $targetDeviceName.',
              error: 'Adapter Bluetooth tidak aktif.',
            );
            return;
          }
        } else {
          _setStatus(
            BleConnectionStatus.disconnected,
            'Nyalakan Bluetooth di pengaturan perangkat Anda.',
            error: 'Adapter Bluetooth tidak aktif.',
          );
          return;
        }
      }
    } catch (e) {
      debugPrint('[BLE] Adapter check warning: $e');
    }

    // 4. Cek apakah FITFORM-Dumbbell sudah terhubung di level sistem sebelumnya
    try {
      final connectedDevices = FlutterBluePlus.connectedDevices;
      for (final device in connectedDevices) {
        if (_matchesTargetDevice(device.platformName, const [])) {
          await _connectToDevice(device);
          return;
        }
      }
    } catch (e) {
      debugPrint('[BLE] Connected devices check error: $e');
    }

    // 5. Mulai pemindaian BLE
    await _cleanupScanSubscriptions();
    _setStatus(
      BleConnectionStatus.scanning,
      'Memindai "$targetDeviceName"... Pastikan XIAO ESP32-S3 menyala.',
    );

    final targetServiceGuid = Guid(serviceUuid);

    _scanResultsSub = FlutterBluePlus.scanResults.listen((results) async {
      if (_connectInProgress) return;

      for (final result in results) {
        final platformName = result.device.platformName;
        final advName = result.advertisementData.advName;
        final advServices = result.advertisementData.serviceUuids;

        final nameMatched = _matchesTargetDevice(platformName, advServices, advName: advName);
        final serviceMatched = advServices.any((u) => u == targetServiceGuid);

        if (nameMatched || serviceMatched) {
          _connectInProgress = true;
          await _stopScanQuietly();
          await _connectToDevice(result.device);
          return;
        }
      }
    }, onError: (Object error) {
      _setStatus(
        BleConnectionStatus.disconnected,
        'Gagal memindai BLE.',
        error: error.toString(),
      );
    });

    _isScanningSub = FlutterBluePlus.isScanning.listen((scanning) {
      if (!scanning && _status == BleConnectionStatus.scanning && !_connectInProgress) {
        _setStatus(
          BleConnectionStatus.disconnected,
          '"$targetDeviceName" tidak ditemukan. Dekatkan alat lalu coba pindai ulang.',
          error: 'Perangkat tidak ditemukan dalam ${timeout.inSeconds} detik.',
        );
      }
    });

    try {
      await FlutterBluePlus.startScan(
        timeout: timeout,
        androidUsesFineLocation: true,
      );
    } catch (e) {
      await _cleanupScanSubscriptions();
      _setStatus(
        BleConnectionStatus.disconnected,
        'Gagal memulai scan BLE: $e',
        error: e.toString(),
      );
    }
  }

  bool _matchesTargetDevice(
    String platformName,
    List<Guid> serviceUuids, {
    String advName = '',
  }) {
    final targetLower = targetDeviceName.toLowerCase();
    return platformName.trim().toLowerCase() == targetLower ||
        advName.trim().toLowerCase() == targetLower ||
        platformName.trim().toLowerCase().contains(targetLower) ||
        advName.trim().toLowerCase().contains(targetLower);
  }

  Future<void> _connectToDevice(BluetoothDevice device) async {
    _setStatus(
      BleConnectionStatus.connecting,
      'Menghubungkan ke $targetDeviceName...',
    );

    try {
      await _connectionStateSub?.cancel();
      await _notifySub?.cancel();

      await device.connect(
        timeout: const Duration(seconds: 12),
        autoConnect: false,
      );

      _connectedDevice = device;

      // Negosiasi MTU agar paket JSON ~110 byte dari ESP32-S3 tidak terpotong di batas 20 byte
      if (Platform.isAndroid) {
        try {
          await device.requestMtu(256);
        } catch (e) {
          debugPrint('[BLE] requestMtu optional warning: $e');
        }
      }

      // Pantau status putus koneksi secara real-time
      _connectionStateSub = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) {
          _notifySub?.cancel();
          _notifySub = null;
          _notifyCharacteristic = null;
          _rxBuffer = '';
          _connectInProgress = false;
          _setStatus(
            BleConnectionStatus.disconnected,
            'Koneksi ke $targetDeviceName terputus.',
          );
        }
      });

      // Temukan Service & Notify Characteristic sesuai UUID firmware ESP32-S3
      final services = await device.discoverServices();
      final targetServiceGuid = Guid(serviceUuid);
      final targetCharGuid = Guid(notifyCharacteristicUuid);

      BluetoothCharacteristic? foundChar;
      for (final service in services) {
        if (service.uuid == targetServiceGuid) {
          for (final characteristic in service.characteristics) {
            if (characteristic.uuid == targetCharGuid) {
              foundChar = characteristic;
              break;
            }
          }
        }
        if (foundChar != null) break;
      }

      if (foundChar == null) {
        await device.disconnect();
        _connectedDevice = null;
        _connectInProgress = false;
        _setStatus(
          BleConnectionStatus.disconnected,
          'Karakteristik telemetri BLE tidak ditemukan pada perangkat.',
          error: 'UUID $notifyCharacteristicUuid tidak ditemukan di service $serviceUuid.',
        );
        return;
      }

      _notifyCharacteristic = foundChar;
      _rxBuffer = '';

      // Subscribe notifikasi JSON 500 ms
      await foundChar.setNotifyValue(true);
      _notifySub = foundChar.onValueReceived.listen(
        _handleRawNotifyBytes,
        onError: (Object err) {
          debugPrint('[BLE] Notify stream error: $err');
        },
      );

      _setStatus(
        BleConnectionStatus.connected,
        'Terhubung ke $targetDeviceName',
      );
    } catch (e) {
      _connectInProgress = false;
      try {
        await device.disconnect();
      } catch (_) {}
      _connectedDevice = null;
      _setStatus(
        BleConnectionStatus.disconnected,
        'Gagal terhubung ke $targetDeviceName.',
        error: e.toString(),
      );
    }
  }

  /// Decode UTF-8 & parse JSON payload dari ESP32-S3 secara aman (mendukung chunked buffer)
  void _handleRawNotifyBytes(List<int> bytes) {
    if (bytes.isEmpty) return;

    try {
      final chunk = utf8.decode(bytes, allowMalformed: true).trim();
      if (chunk.isEmpty) return;

      // Kasus normal (MTU >= 128): 1 paket utuh JSON {"label":...}
      if (chunk.startsWith('{') && chunk.endsWith('}')) {
        _rxBuffer = '';
        _parseJsonString(chunk);
        return;
      }

      // Fallback bila MTU terbatas dan paket JSON terpecah beberapa notifikasi
      _rxBuffer += chunk;
      final startIdx = _rxBuffer.indexOf('{');
      final endIdx = _rxBuffer.lastIndexOf('}');
      if (startIdx != -1 && endIdx > startIdx) {
        final candidate = _rxBuffer.substring(startIdx, endIdx + 1);
        _rxBuffer = _rxBuffer.substring(endIdx + 1);
        _parseJsonString(candidate);
      } else if (_rxBuffer.length > 512) {
        _rxBuffer = '';
      }
    } catch (e) {
      debugPrint('[BLE] Decode error: $e');
    }
  }

  void _parseJsonString(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return;

      final payload = BleTelemetryPayload.fromJson(decoded);
      _latestPayload = payload;

      if (!_telemetryController.isClosed) {
        _telemetryController.add(payload);
      }
      _safeNotify();
    } catch (e) {
      debugPrint('[BLE] JSON parse error ($rawJson): $e');
    }
  }

  Future<void> disconnect() async {
    await _stopScanQuietly();
    await _cleanupScanSubscriptions();
    await _notifySub?.cancel();
    _notifySub = null;

    if (_notifyCharacteristic != null) {
      try {
        await _notifyCharacteristic!.setNotifyValue(false);
      } catch (_) {}
      _notifyCharacteristic = null;
    }

    if (_connectedDevice != null) {
      try {
        await _connectedDevice!.disconnect();
      } catch (_) {}
      _connectedDevice = null;
    }

    await _connectionStateSub?.cancel();
    _connectionStateSub = null;
    _rxBuffer = '';
    _connectInProgress = false;

    _setStatus(
      BleConnectionStatus.disconnected,
      'Terputus dari $targetDeviceName',
    );
  }

  Future<void> _stopScanQuietly() async {
    try {
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }
    } catch (_) {}
  }

  Future<void> _cleanupScanSubscriptions() async {
    await _scanResultsSub?.cancel();
    _scanResultsSub = null;
    await _isScanningSub?.cancel();
    _isScanningSub = null;
  }

  @override
  void dispose() {
    _isDisposed = true;
    _stopScanQuietly();
    _scanResultsSub?.cancel();
    _isScanningSub?.cancel();
    _connectionStateSub?.cancel();
    _notifySub?.cancel();
    _telemetryController.close();
    super.dispose();
  }
}
