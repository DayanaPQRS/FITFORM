import 'dart:math';

/// Profil penyesuaian latihan & kecepatan (tempo) berbasis usia pengguna
class AgeWorkoutProfile {
  final int? age;
  final String ageGroupLabel;
  final int recommendedReps;
  final String tempoGuide;
  final String tempoShort;
  final String coachingNote;
  final double swaySafetyCapDegrees;

  const AgeWorkoutProfile({
    required this.age,
    required this.ageGroupLabel,
    required this.recommendedReps,
    required this.tempoGuide,
    required this.tempoShort,
    required this.coachingNote,
    required this.swaySafetyCapDegrees,
  });

  factory AgeWorkoutProfile.fromAge(int? age) {
    if (age == null || age <= 0) {
      return const AgeWorkoutProfile(
        age: null,
        ageGroupLabel: 'Standar (Atur usia di Profil)',
        recommendedReps: 12,
        tempoGuide: 'Terkontrol (2 dtk naik • 2 dtk turun)',
        tempoShort: 'Tempo 2-2 dtk',
        coachingNote: 'Lengkapi usia di Profil untuk penyesuaian tempo & target otomatis.',
        swaySafetyCapDegrees: 15.0,
      );
    }

    if (age < 18) {
      return AgeWorkoutProfile(
        age: age,
        ageGroupLabel: 'Remaja ($age th)',
        recommendedReps: 10,
        tempoGuide: 'Terkontrol (2 dtk naik • 2 dtk turun)',
        tempoShort: 'Tempo 2-2 dtk',
        coachingNote: 'Fokus penguasaan teknik & stabilitas tubuh dengan beban ringan.',
        swaySafetyCapDegrees: 12.0,
      );
    }

    if (age <= 35) {
      return AgeWorkoutProfile(
        age: age,
        ageGroupLabel: 'Dewasa Muda ($age th)',
        recommendedReps: 12,
        tempoGuide: 'Ritme Optimal (2 dtk naik • 2 dtk turun)',
        tempoShort: 'Tempo 2-2 dtk',
        coachingNote: 'Ritme hipertrofi optimal untuk kekuatan dan ketepatan bentuk gerakan.',
        swaySafetyCapDegrees: 15.0,
      );
    }

    if (age <= 50) {
      return AgeWorkoutProfile(
        age: age,
        ageGroupLabel: 'Dewasa ($age th)',
        recommendedReps: 10,
        tempoGuide: 'Stabil & Terukur (2 dtk naik • 3 dtk turun)',
        tempoShort: 'Tempo 2-3 dtk',
        coachingNote: 'Perlambat fase turun untuk menjaga kekuatan otot dan kesehatan sendi.',
        swaySafetyCapDegrees: 13.0,
      );
    }

    return AgeWorkoutProfile(
      age: age,
      ageGroupLabel: 'Senior / Joint-Safe ($age th)',
      recommendedReps: 8,
      tempoGuide: 'Lembut & Aman Sendi (3 dtk naik • 3 dtk turun)',
      tempoShort: 'Tempo 3-3 dtk',
      coachingNote: 'Utamakan tempo lambat terkontrol & hindari ayunan tubuh berlebih.',
      swaySafetyCapDegrees: 11.0,
    );
  }

  /// Menyesuaikan batas toleransi ayunan torso sesuai usia agar lebih protektif
  double adjustedMaxTorsoSway(double exerciseDefaultSway) {
    return min(exerciseDefaultSway, swaySafetyCapDegrees);
  }
}

class UserModel {
  final int id;
  final String name;
  final String email;
  final String role;
  final String? avatar;
  final String? gender;
  final String? birthDate;
  final int? age;
  final double? heightCm;
  final double? weightKg;

  UserModel({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    this.avatar,
    this.gender,
    this.birthDate,
    this.age,
    this.heightCm,
    this.weightKg,
  });

  /// Mengambil usia efektif dari field `age` atau dihitung otomatis dari `birthDate`
  int? get effectiveAge {
    if (age != null && age! > 0) return age;
    if (birthDate == null || birthDate!.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(birthDate!.trim());
    if (parsed == null) return null;
    final now = DateTime.now();
    int years = now.year - parsed.year;
    if (now.month < parsed.month || (now.month == parsed.month && now.day < parsed.day)) {
      years--;
    }
    return years > 0 ? years : null;
  }

  /// Profil penyesuaian latihan & tempo berdasarkan usia pengguna
  AgeWorkoutProfile get workoutProfile => AgeWorkoutProfile.fromAge(effectiveAge);

  /// Konversi input usia (tahun) menjadi string `YYYY-01-01` agar cocok dengan kolom `birth_date` Laravel
  static String birthDateFromAge(int age) {
    final safeAge = age.clamp(10, 100);
    final birthYear = DateTime.now().year - safeAge;
    return '$birthYear-01-01';
  }

  UserModel copyWith({
    int? id,
    String? name,
    String? email,
    String? role,
    String? avatar,
    String? gender,
    String? birthDate,
    int? age,
    double? heightCm,
    double? weightKg,
  }) {
    return UserModel(
      id: id ?? this.id,
      name: name ?? this.name,
      email: email ?? this.email,
      role: role ?? this.role,
      avatar: avatar ?? this.avatar,
      gender: gender ?? this.gender,
      birthDate: birthDate ?? this.birthDate,
      age: age ?? this.age,
      heightCm: heightCm ?? this.heightCm,
      weightKg: weightKg ?? this.weightKg,
    );
  }

  factory UserModel.fromJson(Map<String, dynamic> json) {
    final rawBirthDate = json['birth_date']?.toString();
    final rawAge = json['age'] != null ? int.tryParse(json['age'].toString()) : null;

    return UserModel(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id'].toString()) ?? 0,
      name: json['name'] ?? '',
      email: json['email'] ?? '',
      role: json['role'] ?? 'user',
      avatar: json['avatar'],
      gender: json['gender']?.toString(),
      birthDate: (rawBirthDate != null && rawBirthDate.isNotEmpty) ? rawBirthDate : null,
      age: rawAge,
      heightCm: json['height_cm'] != null
          ? double.tryParse(json['height_cm'].toString())
          : null,
      weightKg: json['weight_kg'] != null
          ? double.tryParse(json['weight_kg'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'email': email,
      'role': role,
      'avatar': avatar,
      if (gender != null) 'gender': gender,
      if (birthDate != null) 'birth_date': birthDate,
      if (effectiveAge != null) 'age': effectiveAge,
      if (heightCm != null) 'height_cm': heightCm,
      if (weightKg != null) 'weight_kg': weightKg,
    };
  }
}
