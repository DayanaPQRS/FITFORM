import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api_service.dart';
import 'workout_engine.dart';

/// Baris perbandingan performa 2 sesi terakhir untuk setiap jenis gerakan
class MovementComparisonRow {
  final String movementName;
  final double? previousAccuracy;
  final double latestAccuracy;
  final double? deltaPercent;

  const MovementComparisonRow({
    required this.movementName,
    required this.previousAccuracy,
    required this.latestAccuracy,
    required this.deltaPercent,
  });

  String get previousLabel =>
      previousAccuracy != null ? '${previousAccuracy!.round()}%' : '-';

  String get latestLabel => '${latestAccuracy.round()}%';

  String get changeLabel {
    if (deltaPercent == null) return 'Baru';
    final rounded = deltaPercent!.round();
    if (rounded > 0) return '+$rounded%';
    if (rounded < 0) return '$rounded%';
    return '0%';
  }

  bool get isNegative => deltaPercent != null && deltaPercent!.round() < 0;
  bool get isNeutral => deltaPercent == null || deltaPercent!.round() == 0;
}

/// Ringkasan statistik dinamis yang dihitung dari hasil sesi latihan nyata
class WorkoutAnalyticsSummary {
  final bool isWeekly;
  final int totalSessionsAllTime;
  final int periodSessions;
  final int periodValidReps;
  final int periodAnomalyReps;
  final int periodDurationSeconds;
  final double periodAvgAccuracy;
  final double periodCaloriesBurned;

  // Tren perbandingan terhadap periode sebelumnya
  final String repsTrendLabel;
  final bool isRepsTrendNegative;
  final bool hasPreviousPeriodData;

  // Data Grafik Kurva Spline (repetisi sah per hari / per minggu)
  final List<double> splinePoints;
  final List<String> xLabels;
  final double splineMaxY;

  // Data Bar Konsistensi Harian / Mingguan (akurasi form 0.0 .. 1.0)
  final List<double> barFractions;
  final List<bool> barHasData;
  final List<String> barLabels;
  final int highestBarIndex;
  final String consistencyDeltaLabel;
  final bool isConsistencyDeltaNegative;

  // Tabel Perbandingan 2 Sesi Terakhir per Gerakan
  final List<MovementComparisonRow> movementComparisons;

  // Info sumber data
  final int syncedServerCount;
  final int localUnsyncedCount;

  const WorkoutAnalyticsSummary({
    required this.isWeekly,
    required this.totalSessionsAllTime,
    required this.periodSessions,
    required this.periodValidReps,
    required this.periodAnomalyReps,
    required this.periodDurationSeconds,
    required this.periodAvgAccuracy,
    required this.periodCaloriesBurned,
    required this.repsTrendLabel,
    required this.isRepsTrendNegative,
    required this.hasPreviousPeriodData,
    required this.splinePoints,
    required this.xLabels,
    required this.splineMaxY,
    required this.barFractions,
    required this.barHasData,
    required this.barLabels,
    required this.highestBarIndex,
    required this.consistencyDeltaLabel,
    required this.isConsistencyDeltaNegative,
    required this.movementComparisons,
    required this.syncedServerCount,
    required this.localUnsyncedCount,
  });

  bool get hasAnyWorkoutData => totalSessionsAllTime > 0;
  bool get hasPeriodData => periodSessions > 0;

  /// Format durasi pintar: tampilkan detik jika < 1 menit agar sesi uji singkat tetap terbaca akurat
  String get formattedDurationValue {
    if (periodDurationSeconds <= 0) return '0';
    if (periodDurationSeconds < 60) return '$periodDurationSeconds';
    return '${(periodDurationSeconds / 60).round()}';
  }

  String get formattedDurationUnit {
    if (periodDurationSeconds > 0 && periodDurationSeconds < 60) return 'dtk';
    return 'mnt';
  }
}

/// Service untuk penyimpanan riwayat sesi lokal persisten + penggabungan data server Laravel
/// + kalkulasi statistik Mingguan & Bulanan 100% berbasis hasil latihan nyata.
class WorkoutAnalyticsService {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  /// Notifier global yang naik setiap ada sesi latihan baru selesai/tersimpan
  /// agar tab Statistik & Riwayat otomatis me-refresh dirinya.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static String _storageKeyForUser(int userId) => 'fitform_local_sessions_u_$userId';

  static void notifyDataChanged() {
    revision.value = revision.value + 1;
  }

  /// Simpan ringkasan sesi yang baru selesai ke storage lokal perangkat
  /// (mengembalikan `local_id` agar bisa ditandai tersinkron jika berhasil upload ke Laravel)
  static Future<String> saveLocalSession(
    WorkoutEngine engine, {
    required int userId,
    bool synced = false,
  }) async {
    final localId =
        'local_${DateTime.now().millisecondsSinceEpoch}_${engine.exercise.id}';
    final startedAt = (engine.startedAt ?? DateTime.now()).toIso8601String();
    final endedAt = (engine.endedAt ?? DateTime.now()).toIso8601String();

    final record = <String, dynamic>{
      'local_id': localId,
      'exercise_id': engine.exercise.id,
      'exercise': {
        'id': engine.exercise.id,
        'name': engine.exercise.name,
        'target_muscle': engine.exercise.targetMuscle,
      },
      'started_at': startedAt,
      'ended_at': endedAt,
      'duration_seconds': engine.durationSeconds,
      'total_reps_valid': engine.validReps,
      'total_reps_anomaly': engine.anomalyReps,
      'form_accuracy_percentage': engine.formAccuracyPercentage,
      'calories_burned': engine.caloriesBurned,
      'synced': synced,
    };

    final existing = await _readLocalSessions(userId);
    existing.insert(0, record);

    // Batasi maksimal 200 sesi lokal terakhir agar storage tetap ringan
    if (existing.length > 200) {
      existing.removeRange(200, existing.length);
    }

    await _writeLocalSessions(userId, existing);
    notifyDataChanged();
    return localId;
  }

  /// Tandai sesi lokal sudah berhasil tersinkron ke server Laravel agar tidak tampil ganda
  static Future<void> markLocalSessionSynced({
    required int userId,
    required String localId,
  }) async {
    final existing = await _readLocalSessions(userId);
    bool changed = false;
    for (final item in existing) {
      if (item['local_id'] == localId) {
        item['synced'] = true;
        changed = true;
        break;
      }
    }
    if (changed) {
      await _writeLocalSessions(userId, existing);
    }
    notifyDataChanged();
  }

  static Future<List<Map<String, dynamic>>> _readLocalSessions(int userId) async {
    try {
      final raw = await _storage.read(key: _storageKeyForUser(userId));
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (e) {
      debugPrint('WorkoutAnalyticsService readLocalSessions error: $e');
    }
    return [];
  }

  static Future<void> _writeLocalSessions(
    int userId,
    List<Map<String, dynamic>> sessions,
  ) async {
    try {
      await _storage.write(
        key: _storageKeyForUser(userId),
        value: jsonEncode(sessions),
      );
    } catch (e) {
      debugPrint('WorkoutAnalyticsService writeLocalSessions error: $e');
    }
  }

  /// Ambil dan gabungkan seluruh sesi nyata dari backend Laravel + sesi lokal yang belum tersinkron
  static Future<MergedSessionsResult> getMergedSessions({
    required int userId,
    required ApiService apiService,
  }) async {
    final serverSessions = await apiService.getWorkoutSessions(perPage: 100);
    final localSessions = await _readLocalSessions(userId);

    // Buat fingerprint sederhana dari sesi server (exercise_id + tanggal + menit + validReps)
    // untuk mencegah duplikasi bila sesi lokal sudah pernah terkirim ke server
    final serverFingerprints = <String>{};
    for (final s in serverSessions) {
      serverFingerprints.add(_sessionFingerprint(s));
    }

    final merged = <Map<String, dynamic>>[];
    for (final s in serverSessions) {
      final copy = Map<String, dynamic>.from(s);
      copy['_source'] = 'server';
      merged.add(copy);
    }

    int localUnsyncedCount = 0;
    for (final local in localSessions) {
      final isMarkedSynced = local['synced'] == true;
      final fp = _sessionFingerprint(local);
      final alreadyOnServer = serverFingerprints.contains(fp);

      // Jika server online & sesi sudah ada di server (atau sudah ditandai synced dan server mengembalikan data), lewati duplikat
      if (alreadyOnServer || (isMarkedSynced && serverSessions.isNotEmpty)) {
        continue;
      }

      final copy = Map<String, dynamic>.from(local);
      copy['_source'] = 'local';
      merged.add(copy);
      localUnsyncedCount++;
    }

    // Urutkan dari sesi terbaru ke terlama
    merged.sort((a, b) {
      final da = _parseDate(a['started_at']) ?? DateTime.fromMillisecondsSinceEpoch(0);
      final db = _parseDate(b['started_at']) ?? DateTime.fromMillisecondsSinceEpoch(0);
      return db.compareTo(da);
    });

    return MergedSessionsResult(
      sessions: merged,
      serverCount: serverSessions.length,
      localUnsyncedCount: localUnsyncedCount,
    );
  }

  static String _sessionFingerprint(Map<String, dynamic> s) {
    final exId = s['exercise_id'] ?? s['exercise']?['id'] ?? 0;
    final dt = _parseDate(s['started_at']);
    final timeBucket = dt != null
        ? '${dt.year}-${dt.month}-${dt.day}-${dt.hour}-${dt.minute}'
        : '';
    final valid = _toInt(s['total_reps_valid']);
    final anomaly = _toInt(s['total_reps_anomaly']);
    return '$exId|$timeBucket|$valid|$anomaly';
  }

  /// Hitung seluruh metrik, kurva spline, bar konsistensi, dan tabel 2 sesi terakhir dari sesi nyata
  static WorkoutAnalyticsSummary computeSummary({
    required List<Map<String, dynamic>> sessions,
    required bool isWeekly,
    int syncedServerCount = 0,
    int localUnsyncedCount = 0,
  }) {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);

    // ==========================================
    // 1. TENTUKAN RENTANG WAKTU PERIODE INI & PERIODE SEBELUMNYA
    // ==========================================
    // Mingguan: Senin minggu ini s.d. Minggu minggu ini (7 hari)
    final mondayThisWeek = todayStart.subtract(Duration(days: now.weekday - 1));
    final mondayNextWeek = mondayThisWeek.add(const Duration(days: 7));
    final mondayPrevWeek = mondayThisWeek.subtract(const Duration(days: 7));

    // Bulanan: 4 minggu terakhir (28 hari berakhir hari ini, dibagi 4 blok 7 harian: Mgg 1 .. Mgg 4)
    final monthWindowEnd = todayStart.add(const Duration(days: 1));
    final monthWindowStart = monthWindowEnd.subtract(const Duration(days: 28));
    final prevMonthWindowStart = monthWindowStart.subtract(const Duration(days: 28));

    final currentStart = isWeekly ? mondayThisWeek : monthWindowStart;
    final currentEnd = isWeekly ? mondayNextWeek : monthWindowEnd;
    final prevStart = isWeekly ? mondayPrevWeek : prevMonthWindowStart;
    final prevEnd = currentStart;

    final currentSessions = <Map<String, dynamic>>[];
    final previousSessions = <Map<String, dynamic>>[];

    for (final s in sessions) {
      final dt = _parseDate(s['started_at']);
      if (dt == null) continue;
      final localDt = dt.toLocal();

      if (!localDt.isBefore(currentStart) && localDt.isBefore(currentEnd)) {
        currentSessions.add(s);
      } else if (!localDt.isBefore(prevStart) && localDt.isBefore(prevEnd)) {
        previousSessions.add(s);
      }
    }

    // ==========================================
    // 2. AGREGASI METRIK UTAMA PERIODE INI & SEBELUMNYA
    // ==========================================
    int periodValidReps = 0;
    int periodAnomalyReps = 0;
    int periodDurationSeconds = 0;
    double periodCalories = 0.0;
    double periodAccuracySum = 0.0;

    for (final s in currentSessions) {
      periodValidReps += _toInt(s['total_reps_valid']);
      periodAnomalyReps += _toInt(s['total_reps_anomaly']);
      periodDurationSeconds += _toInt(s['duration_seconds']);
      periodCalories += _toDouble(s['calories_burned']);
      periodAccuracySum += _toDouble(s['form_accuracy_percentage']);
    }

    final double periodAvgAccuracy = currentSessions.isEmpty
        ? 0.0
        : (periodAccuracySum / currentSessions.length);

    int prevValidReps = 0;
    double prevAccuracySum = 0.0;
    for (final s in previousSessions) {
      prevValidReps += _toInt(s['total_reps_valid']);
      prevAccuracySum += _toDouble(s['form_accuracy_percentage']);
    }
    final double prevAvgAccuracy = previousSessions.isEmpty
        ? 0.0
        : (prevAccuracySum / previousSessions.length);

    // Hitung label tren repetisi
    String repsTrendLabel;
    bool isRepsTrendNegative = false;
    final bool hasPrevData = previousSessions.isNotEmpty;

    if (currentSessions.isEmpty) {
      repsTrendLabel = '0%';
    } else if (prevValidReps <= 0) {
      repsTrendLabel = 'Baru';
    } else {
      final pct = (((periodValidReps - prevValidReps) / prevValidReps) * 100).round();
      isRepsTrendNegative = pct < 0;
      repsTrendLabel = pct > 0 ? '+$pct%' : '$pct%';
    }

    // ==========================================
    // 3. DATA KURVA SPLINE & BAR KONSISTENSI
    // ==========================================
    final int bucketCount = isWeekly ? 7 : 4;
    final List<double> bucketReps = List<double>.filled(bucketCount, 0.0);
    final List<double> bucketAccSum = List<double>.filled(bucketCount, 0.0);
    final List<int> bucketSessionCount = List<int>.filled(bucketCount, 0);

    for (final s in currentSessions) {
      final dt = _parseDate(s['started_at'])?.toLocal();
      if (dt == null) continue;

      int idx;
      if (isWeekly) {
        idx = (dt.weekday - 1).clamp(0, 6);
      } else {
        final daysFromStart = dt.difference(monthWindowStart).inDays;
        idx = (daysFromStart ~/ 7).clamp(0, 3);
      }

      bucketReps[idx] += _toInt(s['total_reps_valid']).toDouble();
      bucketAccSum[idx] += _toDouble(s['form_accuracy_percentage']);
      bucketSessionCount[idx] += 1;
    }

    // Hitung skala sumbu Y grafik spline agar kurva selalu proporsional
    final double rawMaxReps = bucketReps.fold<double>(0.0, max);
    final double splineMaxY = _computeNiceMaxY(rawMaxReps);

    // Hitung fraksi bar konsistensi harian/mingguan (berdasarkan akurasi form 0..100%)
    final List<double> barFractions = List<double>.filled(bucketCount, 0.0);
    final List<bool> barHasData = List<bool>.filled(bucketCount, false);
    int highestBarIndex = -1;
    double highestBarVal = -1.0;

    for (int i = 0; i < bucketCount; i++) {
      if (bucketSessionCount[i] > 0) {
        final avgAcc = (bucketAccSum[i] / bucketSessionCount[i]).clamp(0.0, 100.0);
        barFractions[i] = (avgAcc / 100.0).clamp(0.15, 1.0);
        barHasData[i] = true;
        if (avgAcc >= highestBarVal) {
          highestBarVal = avgAcc;
          highestBarIndex = i;
        }
      } else {
        barFractions[i] = 0.10; // Placeholder bar rendah untuk hari tanpa latihan
        barHasData[i] = false;
      }
    }

    // Hitung delta konsistensi form
    String consistencyDeltaLabel;
    bool isConsistencyDeltaNegative = false;
    if (currentSessions.isEmpty) {
      consistencyDeltaLabel = '0%';
    } else if (previousSessions.isNotEmpty) {
      final diff = (periodAvgAccuracy - prevAvgAccuracy).round();
      isConsistencyDeltaNegative = diff < 0;
      consistencyDeltaLabel = diff > 0 ? '+$diff%' : '$diff%';
    } else if (currentSessions.length >= 2) {
      // Jika belum ada periode sebelumnya tapi sudah >= 2 sesi di periode ini, bandingkan sesi terbaru vs sebelumnya
      final latestAcc = _toDouble(currentSessions.first['form_accuracy_percentage']);
      final prevAcc = _toDouble(currentSessions[1]['form_accuracy_percentage']);
      final diff = (latestAcc - prevAcc).round();
      isConsistencyDeltaNegative = diff < 0;
      consistencyDeltaLabel = diff > 0 ? '+$diff%' : '$diff%';
    } else {
      consistencyDeltaLabel = '${periodAvgAccuracy.round()}%';
    }

    // ==========================================
    // 4. TABEL PERFORMA 2 SESI TERAKHIR PER GERAKAN
    // ==========================================
    final Map<String, List<double>> accuraciesByMovement = {};
    for (final s in sessions) {
      final name = (s['exercise']?['name'] ?? s['exercise_name'] ?? 'Latihan Dumbbell')
          .toString()
          .trim();
      final acc = _toDouble(s['form_accuracy_percentage']);
      accuraciesByMovement.putIfAbsent(name, () => []);
      if (accuraciesByMovement[name]!.length < 2) {
        accuraciesByMovement[name]!.add(acc);
      }
    }

    final comparisons = <MovementComparisonRow>[];
    accuraciesByMovement.forEach((movementName, accList) {
      if (accList.isEmpty) return;
      final latest = accList[0];
      final previous = accList.length >= 2 ? accList[1] : null;
      final delta = previous != null ? (latest - previous) : null;
      comparisons.add(
        MovementComparisonRow(
          movementName: movementName,
          previousAccuracy: previous,
          latestAccuracy: latest,
          deltaPercent: delta,
        ),
      );
    });

    final xLabels = isWeekly
        ? const ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min']
        : const ['Mgg 1', 'Mgg 2', 'Mgg 3', 'Mgg 4'];

    final barLabels = isWeekly
        ? const ['S', 'S', 'R', 'K', 'J', 'S', 'M']
        : const ['M1', 'M2', 'M3', 'M4'];

    return WorkoutAnalyticsSummary(
      isWeekly: isWeekly,
      totalSessionsAllTime: sessions.length,
      periodSessions: currentSessions.length,
      periodValidReps: periodValidReps,
      periodAnomalyReps: periodAnomalyReps,
      periodDurationSeconds: periodDurationSeconds,
      periodAvgAccuracy: periodAvgAccuracy,
      periodCaloriesBurned: periodCalories,
      repsTrendLabel: repsTrendLabel,
      isRepsTrendNegative: isRepsTrendNegative,
      hasPreviousPeriodData: hasPrevData,
      splinePoints: bucketReps,
      xLabels: xLabels,
      splineMaxY: splineMaxY,
      barFractions: barFractions,
      barHasData: barHasData,
      barLabels: barLabels,
      highestBarIndex: highestBarIndex,
      consistencyDeltaLabel: consistencyDeltaLabel,
      isConsistencyDeltaNegative: isConsistencyDeltaNegative,
      movementComparisons: comparisons,
      syncedServerCount: syncedServerCount,
      localUnsyncedCount: localUnsyncedCount,
    );
  }

  /// Menentukan skala maksimum sumbu Y grafik agar rapi (kelipatan 10/20/50/100)
  static double _computeNiceMaxY(double rawMax) {
    if (rawMax <= 10) return 10.0;
    if (rawMax <= 20) return 20.0;
    if (rawMax <= 40) return 40.0;
    if (rawMax <= 60) return 60.0;
    if (rawMax <= 100) return 100.0;
    return ((rawMax / 50).ceil() * 50).toDouble();
  }

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString());
  }

  static int _toInt(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString()) ?? 0;
  }

  static double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString()) ?? 0.0;
  }
}

class MergedSessionsResult {
  final List<Map<String, dynamic>> sessions;
  final int serverCount;
  final int localUnsyncedCount;

  const MergedSessionsResult({
    required this.sessions,
    required this.serverCount,
    required this.localUnsyncedCount,
  });
}
